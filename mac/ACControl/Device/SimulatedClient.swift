#if DEBUG
import Foundation

/// An AC that exists only in memory, for tests and for looking at every state of the app.
///
/// Start a Debug build with `AC_SIMULATE=full`, or another ``Preset``, to use one. In its login,
/// the password `wrong` and the code `000000` are refused, and everything else works.
final class SimulatedClient: DeviceClient {
    /// The kinds of AC and the situations it can act out.
    ///
    /// - `full`: Every mode, fan speed and feature.
    /// - `limited`: Three modes, three fan speeds and a smaller temperature range.
    /// - `noFans`, `noFeatures`, `noRoom`: No fan speeds, no features, or no room temperature.
    /// - `coolOnly`: An AC that reports nothing about itself, so it has only Cool.
    /// - `filter`: Can say that its filter is due.
    /// - `window`, `wall`: Another kind of AC, so another picture.
    /// - `portable`: Like the real AC this app was made for: Cool, Dry and Fan, and no features.
    /// - `offline`, `acOffline`, `stopped`, `connecting`, `loggedOut`, `noAppliance`: The connection
    ///   stays in this state.
    /// - `loginExpired`: Someone is logged in, but GE no longer accepts it.
    /// - `refusing`: No change works.
    enum Preset: String, CaseIterable {
        case full, limited, noFans, noFeatures, coolOnly, noRoom, filter, window, wall, portable
        case offline, acOffline, stopped, connecting, loggedOut, noAppliance, loginExpired, refusing
    }

    var onEvent: ((DeviceEvent) -> Void)?
    /// Every command so far, for tests to look at.
    private(set) var commands: [Command] = []
    /// How long each command takes.
    var answerTime = Duration.seconds(1)
    /// Why the next commands fail, or nil if they work.
    var refusal: DeviceError.Reason?

    /// What this AC can do.
    private(set) var capabilities: Capabilities
    /// What this AC is doing.
    private(set) var state: ACState
    /// Whether the app can reach this AC.
    private var connection = Connection.connected

    /// The newest command.
    ///
    /// The next one waits for it.
    private var last: Task<Void, any Error>?

    /// Who is logged in.
    private var account: Account? = Account(email: "name@example.com", region: "US")
    /// Takes the verification codes that the user types, while a login waits for one.
    private var codes: AsyncStream<String>.Continuation?

    /// Creates a simulated AC.
    ///
    /// - Parameter preset: What it is like.
    init(_ preset: Preset) {
        capabilities = Capabilities(
            applianceID: "simulated", applianceType: "portable", modelName: "GE Profile Portable AC",
            modelNumber: "PPHV10WWF", modes: Mode.allCases, fanSpeeds: FanSpeed.allCases,
            features: Feature.allCases, roomTemperature: true
        )
        state = ACState(
            on: true, mode: .cool, fan: .auto, target: 70, roomTemperature: 73, sleep: false, swing: false
        )
        switch preset {
        case .full: break
        case .limited:
            capabilities.modes = [.cool, .dry, .fan]
            capabilities.fanSpeeds = [.low, .med, .high]
            capabilities.setRange = 64...86
            state.target = 72
            state.fan = .med
        case .noFans: capabilities.fanSpeeds = []
        case .noFeatures: capabilities.features = []
        case .coolOnly: capabilities = Capabilities(applianceID: "simulated")
        case .noRoom: capabilities.roomTemperature = false
        case .filter: capabilities.filterAlert = true
        case .window: capabilities.applianceType = "window"
        case .wall: capabilities.applianceType = "split"
        case .portable:  // the owner's AC
            capabilities.modes = [.cool, .dry, .fan]
            capabilities.features = []
        case .offline: connection = .offline
        case .acOffline: connection = .acOffline
        case .stopped: connection = .stopped
        case .loginExpired: connection = .loggedOut
        case .refusing: refusal = .noAnswer
        case .connecting: connection = .connecting
        case .loggedOut:
            connection = .loggedOut
            account = nil
        case .noAppliance: connection = .noAppliance
        }
    }

    func start() {
        onEvent?(.account(account))
        if [.connected, .offline, .acOffline, .stopped].contains(connection) {
            onEvent?(.capabilities(capabilities))
            onEvent?(.state(state))
        }
        onEvent?(.connection(connection))
    }

    func stop() {}

    /// Answers one command at a time, in order, like the helper.
    func send(_ command: Command) async throws {
        commands.append(command)
        let work = Task { [last, refusal] in
            _ = await last?.result
            try await Task.sleep(for: answerTime)
            if let refusal { throw DeviceError(reason: refusal) }
            try await run(command)
        }
        // A login waits for its code, which is another command
        if case .login = command {} else { last = work }
        try await work.value
    }

    /// Does what a command asks, as the real helper would.
    ///
    /// - Parameter command: What to do.
    /// - Throws: ``DeviceError`` for a wrong password, a wrong code or a cancelled login.
    private func run(_ command: Command) async throws {
        switch command {
        case .set(let changes):
            state.apply(changes)
            onEvent?(.state(state))
        case .reconnect:
            connect(.connecting)
            try await Task.sleep(for: answerTime)
            connect(.connected)
        case .logout:
            account = nil
            onEvent?(.account(nil))
            connect(.loggedOut)
        case .login(let email, let password, let region):
            if password == "wrong" { throw DeviceError(reason: .loginRefused) }
            let (stream, continuation) = AsyncStream.makeStream(of: String.self)
            codes = continuation
            onEvent?(.needsCode)
            for await code in stream where code != "000000" {
                account = Account(email: email, region: region)
                onEvent?(.account(account))
                onEvent?(.capabilities(capabilities))
                onEvent?(.state(state))
                connect(.connected)
                return
            }
            throw DeviceError(reason: .other)
        case .loginCode(let code):
            codes?.yield(code)
            if code == "000000" {
                onEvent?(.needsCode)
                throw DeviceError(reason: .wrongCode)
            }
        case .cancelLogin: codes?.finish()
        }
    }

    /// Changes the AC from outside the app, like someone with the remote control.
    ///
    /// - Parameter change: Changes the AC's state.
    func report(_ change: (inout ACState) -> Void) {
        change(&state)
        onEvent?(.state(state))
    }

    /// Changes the connection and tells the app.
    ///
    /// - Parameter new: The new state of the connection.
    func connect(_ new: Connection) {
        connection = new
        onEvent?(.connection(new))
    }
}
#endif
