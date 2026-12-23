#if DEBUG
import Foundation

/// An AC that exists only in memory, for tests and for looking at every state
/// of the app. Start the app with AC_SIMULATE=full to use one.
final class SimulatedClient: DeviceClient {
    enum Preset: String, CaseIterable {
        case full, limited, noFans, noFeatures, coolOnly, noRoom, filter, window, wall, portable
        case offline, connecting, loggedOut, noAppliance
    }

    var onEvent: ((DeviceEvent) -> Void)?
    private(set) var commands: [Command] = []
    var answerTime = Duration.seconds(1)
    /// The next commands fail with this message.
    var refusal: String?

    private(set) var capabilities: Capabilities
    private(set) var state: ACState
    private var connection = Connection.connected
    private var last: Task<Void, any Error>?
    private var account: Account? = Account(email: "name@example.com", region: "US")
    private var codes: AsyncStream<String>.Continuation?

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
        case .connecting: connection = .connecting
        case .loggedOut:
            connection = .loggedOut
            account = nil
        case .noAppliance: connection = .noAppliance
        }
    }

    func start() {
        onEvent?(.account(account))
        if connection == .connected || connection == .offline {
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
            if let refusal { throw DeviceError(message: refusal) }
            try await run(command)
        }
        // A login waits for its code, which is another command
        if case .login = command {} else { last = work }
        try await work.value
    }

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
            if password == "wrong" { throw DeviceError(message: "The email or password is wrong") }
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
            throw DeviceError(message: "Login cancelled")
        case .loginCode(let code):
            codes?.yield(code)
            if code == "000000" {
                onEvent?(.needsCode)
                throw DeviceError(message: "That code is wrong")
            }
        case .cancelLogin: codes?.finish()
        }
    }

    /// Someone used the remote control, or the AC changed by itself.
    func report(_ change: (inout ACState) -> Void) {
        change(&state)
        onEvent?(.state(state))
    }

    func connect(_ new: Connection) {
        connection = new
        onEvent?(.connection(new))
    }
}
#endif
