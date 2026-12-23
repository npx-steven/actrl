import Foundation
import OSLog

/// Runs the Python helper and talks to it in JSON, one message per line.
///
/// The helper ends by itself when its input closes, so it can't outlive the app,
/// even after a crash.
final class HelperClient: DeviceClient {
    var onEvent: ((DeviceEvent) -> Void)?

    private let program: URL
    private let retryDelays: [Duration]
    private var process: Process?
    private var input: FileHandle?
    private var unread = Data()
    private var startedAt = ContinuousClock.now
    private var failures = 0
    private var restart: Task<Void, Never>?
    private var nextID = 1
    private var waiting: [Int: CheckedContinuation<Void, any Error>] = [:]
    private let log = Logger(subsystem: Bundle.main.bundleIdentifier ?? "AC Control", category: "helper")

    init(
        program: URL,
        retryDelays: [Duration] = [.seconds(1), .seconds(2), .seconds(5), .seconds(15), .seconds(30)]
    ) {
        self.program = program
        self.retryDelays = retryDelays
        signal(SIGPIPE, SIG_IGN)  // writing to a helper that just ended throws instead
    }

    /// The helper inside the app, or the project's own copy while developing.
    static var defaultProgram: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["AC_HELPER"] {
            return URL(filePath: path)
        }
        let repository = URL(filePath: #filePath).appending(path: "../../../..").standardized
        return repository.appending(path: ".venv/bin/ac-helper")
        #else
        return Bundle.main.bundleURL.appending(path: "Contents/Resources/ac-helper/ac-helper")
        #endif
    }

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
            helperEnded()
        }
    }

    func stop() {
        restart?.cancel()
        restart = nil
        process = nil
        try? input?.close()
        input = nil
        failWaiting()
    }

    func send(_ command: Command) async throws {
        guard let input else { throw DeviceError.helperStopped }
        let id = nextID
        nextID += 1
        let line = try JSONEncoder().encode(Message(id: id, command: command)) + Data("\n".utf8)
        try await withCheckedThrowingContinuation { continuation in
            waiting[id] = continuation
            do {
                try input.write(contentsOf: line)
            } catch {
                waiting.removeValue(forKey: id)?.resume(throwing: DeviceError.helperStopped)
            }
        }
    }

    private struct Message: Encodable {
        var id: Int
        var command: Command

        private enum Key: String, CodingKey { case id }

        func encode(to encoder: any Encoder) throws {
            try command.encode(to: encoder)
            var values = encoder.container(keyedBy: Key.self)
            try values.encode(id, forKey: .id)
        }
    }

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
    }

    private func finish(_ id: Int?, _ error: String?) {
        guard let id, let continuation = waiting.removeValue(forKey: id) else { return }
        if let error {
            continuation.resume(throwing: DeviceError(message: error))
        } else {
            continuation.resume()
        }
    }

    private func helperEnded() {
        process = nil
        input = nil
        failWaiting()
        onEvent?(.connection(.offline))

        if ContinuousClock.now - startedAt > .seconds(60) { failures = 0 }
        let delay = retryDelays[min(failures, retryDelays.count - 1)]
        failures += 1
        restart = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.start()
        }
    }

    private func failWaiting() {
        let stopped = waiting.values
        waiting = [:]
        for continuation in stopped { continuation.resume(throwing: DeviceError.helperStopped) }
    }
}
