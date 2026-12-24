import Foundation
import OSLog

/// Runs the Python helper and talks to it in JSON, one message per line.
///
/// Commands go to the helper's standard input. Its standard output brings back the answers and the
/// updates. `src/ge_ac/service.py` is the other side of this conversation and lists all messages.
///
/// The helper ends by itself when its input closes, so it can't outlive the app, even after a
/// crash. If the helper ends first, or stops answering, this class starts it again.
final class HelperClient: DeviceClient {
    var onEvent: ((DeviceEvent) -> Void)?

    /// The helper to run.
    private let program: URL

    /// How long to wait before each new start.
    ///
    /// The last one repeats.
    private let retryDelays: [Duration]

    /// How long the helper may say nothing at all while a command waits for its answer.
    ///
    /// It answers a change within 10 seconds, even if the AC doesn't react.
    private let silenceLimit: Duration

    /// The running helper, or nil while there is none.
    private var process: Process?
    /// The helper's standard input, where commands are written.
    private var input: FileHandle?
    /// What has arrived of a line that isn't complete yet.
    private var unread = Data()
    /// When the helper last started, to tell a crash at the start from one much later.
    private var startedAt = ContinuousClock.now

    /// How often in a row the helper ended soon after its start.
    ///
    /// It picks the next delay.
    private var failures = 0

    /// The wait before the next start.
    private var restart: Task<Void, Never>?

    /// The number for the next command.
    ///
    /// The answer has the same number.
    private var nextID = 1

    /// A command without an answer.
    private struct Waiting {
        /// Continues the code that sent it.
        var continuation: CheckedContinuation<Void, any Error>
        /// Whether the answer should come soon. See ``Command/isAnsweredSoon``.
        var isAnsweredSoon: Bool
    }

    /// The commands without an answer, by their number.
    private var waiting: [Int: Waiting] = [:]

    /// The wait for a sign of life, while the helper owes an answer.
    private var silence: Task<Void, Never>?

    /// Problems for the developer to read in the Console app.
    ///
    /// Commands are never logged, because one of them holds the password.
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "ACtrl", category: "helper")

    /// Prepares the client without starting the helper.
    ///
    /// See ``start()``.
    ///
    /// - Parameters:
    ///   - program: The helper to run.
    ///   - retryDelays: How long to wait before each new start after the helper ends. The last
    ///     one repeats.
    ///   - silenceLimit: How long the helper may say nothing while a command waits. Long enough
    ///     to answer a question from the Keychain, which stops the whole helper.
    init(
        program: URL,
        retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(15), .seconds(30)],
        silenceLimit: Duration = .seconds(60)
    ) {
        self.program = program
        self.retryDelays = retryDelays
        self.silenceLimit = silenceLimit
        signal(SIGPIPE, SIG_IGN)  // writing to a helper that just ended throws instead
    }

    /// Where the helper is.
    ///
    /// The finished app has it inside. A Debug build uses the copy in the project's `.venv`, so
    /// changes to the Python code work without packaging. The environment variable `AC_HELPER` can
    /// point a Debug build to another one.
    static var defaultProgram: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["AC_HELPER"] {
            return URL(filePath: path)
        }
        // This file is four levels down: mac/ACControl/Device/HelperClient.swift.
        let repository = URL(filePath: #filePath).appending(path: "../../../..").standardized
        return repository.appending(path: ".venv/bin/ac-helper")
        #else
        return Bundle.main.bundleURL.appending(path: "Contents/Resources/ac-helper/ac-helper")
        #endif
    }

    /// Starts the helper.
    ///
    /// Does nothing if it is running.
    ///
    /// If the helper can't start, the app says so and this tries again later.
    func start() {
        guard process == nil else { return }
        restart?.cancel()
        restart = nil
        startedAt = .now
        unread = Data()

        let process = Process()
        let commands = Pipe(), messages = Pipe()
        process.executableURL = program
        process.standardInput = commands
        process.standardOutput = messages
        // An empty read means the helper closed its output, after everything it sent
        messages.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty { handle.readabilityHandler = nil }
            DispatchQueue.main.async {
                // Ignore the last words of a helper that has been replaced.
                guard let self, self.process === process else { return }
                if data.isEmpty { self.helperEnded() } else { self.receive(data) }
            }
        }
        do {
            try process.run()
            self.process = process
            input = commands.fileHandleForWriting
        } catch {
            log.error("The helper didn't start: \(error.localizedDescription)")
            messages.fileHandleForReading.readabilityHandler = nil
            helperEnded(didStart: false)
        }
    }

    /// Ends the helper and leaves it off.
    ///
    /// The commands that are still waiting fail.
    func stop() {
        restart?.cancel()
        restart = nil
        process = nil
        // The helper ends when its input closes.
        try? input?.close()
        input = nil
        failWaiting()
    }

    /// Sends a command to the helper and waits for its answer.
    ///
    /// - Parameter command: What to do.
    /// - Throws: ``DeviceError`` with the helper's reason, or with `stopped` if it doesn't run or
    ///   no longer answers.
    func send(_ command: Command) async throws {
        guard let input else { throw DeviceError(reason: .stopped) }
        let id = nextID
        nextID += 1
        let line = try JSONEncoder().encode(Message(id: id, command: command)) + Data("\n".utf8)
        try await withCheckedThrowingContinuation { continuation in
            waiting[id] = Waiting(continuation: continuation, isAnsweredSoon: command.isAnsweredSoon)
            do {
                try input.write(contentsOf: line)
                // An earlier command may have started the wait. This one must not make it longer.
                if silence == nil { waitForSignOfLife() }
            } catch {
                waiting.removeValue(forKey: id)?.continuation.resume(throwing: DeviceError(reason: .stopped))
            }
        }
    }

    /// A command with its number, as one JSON object such as `{"id": 1, "logout": true}`.
    private struct Message: Encodable {
        /// The number that the answer repeats.
        var id: Int

        /// What to do.
        ///
        /// Its own key ends up next to `id`.
        var command: Command

        private enum Key: String, CodingKey { case id }

        func encode(to encoder: any Encoder) throws {
            try command.encode(to: encoder)
            var values = encoder.container(keyedBy: Key.self)
            try values.encode(id, forKey: .id)
        }
    }

    /// Reads the complete lines and keeps the rest for later.
    ///
    /// The helper's output arrives in pieces that can end anywhere, even in the middle of a line. A
    /// line that can't be read is logged and skipped.
    ///
    /// - Parameter data: The newest piece.
    private func receive(_ data: Data) {
        unread += data
        while let end = unread.firstIndex(of: UInt8(ascii: "\n")) {
            let line = Data(unread[..<end])
            unread = Data(unread[(end + 1)...])
            do {
                switch try JSONDecoder().decode(HelperMessage.self, from: line) {
                case .event(let event): onEvent?(event)
                case .reply(let id, let error): finish(id, error)
                }
            } catch {
                log.error("Couldn't read a message from the helper: \(error)")
            }
        }
        waitForSignOfLife()
    }

    /// Starts the wait for the helper's next message, or ends it if no answer is due.
    ///
    /// The clock stands still while the Mac sleeps, because the helper sleeps too.
    private func waitForSignOfLife() {
        silence?.cancel()
        silence = nil
        guard waiting.values.contains(where: \.isAnsweredSoon) else { return }
        silence = Task { [weak self, silenceLimit] in
            try? await Task.sleep(for: silenceLimit, clock: .suspending)
            if !Task.isCancelled { self?.replaceSilentHelper() }
        }
    }

    /// Ends a helper that no longer answers, so that a new one can take over.
    private func replaceSilentHelper() {
        guard let process else { return }
        log.error("The helper stopped answering")
        // It may be too stuck to end by itself, so don't ask.
        kill(process.processIdentifier, SIGKILL)
        helperEnded()
    }

    /// Gives a command its answer.
    ///
    /// - Parameters:
    ///   - id: The command's number.
    ///   - error: Why it failed, or nil if it worked.
    private func finish(_ id: Int?, _ error: DeviceError?) {
        if let error { log.error("A command failed: \(error.reason.rawValue), \(error.details)") }
        guard let id, let continuation = waiting.removeValue(forKey: id)?.continuation else { return }
        if let error {
            continuation.resume(throwing: error)
        } else {
            continuation.resume()
        }
    }

    /// Tells the app and starts the helper again after a while.
    ///
    /// The user only hears of it if starting again doesn't help, because that usually takes just a
    /// second.
    ///
    /// The wait grows with every failure in a row, so a helper that can't run doesn't keep the Mac
    /// busy. After a minute of running well, the count starts over.
    ///
    /// - Parameter didStart: False if macOS couldn't even start it.
    private func helperEnded(didStart: Bool = true) {
        process = nil
        input = nil
        failWaiting()
        if ContinuousClock.now - startedAt > .seconds(60) { failures = 0 }
        onEvent?(.connection(didStart && failures < 2 ? .connecting : .stopped))

        let delay = retryDelays[min(failures, retryDelays.count - 1)]
        failures += 1
        restart = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    /// Fails all commands that will never get an answer.
    private func failWaiting() {
        silence?.cancel()
        silence = nil
        let stopped = waiting.values
        waiting = [:]
        for command in stopped { command.continuation.resume(throwing: DeviceError(reason: .stopped)) }
    }
}
