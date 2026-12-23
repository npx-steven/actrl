import Foundation
import Observation

/// What every screen reads from, and the only thing that sends commands.
///
/// A change shows at once. It stays on top of the AC's own reports until the AC
/// accepts it, and disappears if the AC refuses, which brings back the real value.
@Observable
final class AppModel {
    enum Status: Equatable {
        case connected, syncing, failed, connecting, offline, loggedOut
    }

    enum StepResult {
        case changed, atLimit, ignored
    }

    let settings: AppSettings
    let login: LoginFlow
    private(set) var capabilities: Capabilities?
    private(set) var connection = Connection.connecting
    private(set) var account: Account?
    private(set) var device: Device?

    /// The mode the user just picked, to play its icon's animation. Changes from
    /// elsewhere, such as the remote control, don't set it.
    private(set) var pickedMode: Mode?

    private var reported = ACState()
    private var sending: [(id: Int, changes: Changes)] = []
    private var chosenTarget: Int?  // °F, shown but not sent yet
    private var showsFailure = false

    @ObservationIgnored private let client: any DeviceClient
    @ObservationIgnored private let targetDelay: Duration
    @ObservationIgnored private let failureTime: Duration
    @ObservationIgnored private var nextID = 0
    @ObservationIgnored private var isHolding = false
    @ObservationIgnored private var targetTask: Task<Void, Never>?
    @ObservationIgnored private var failureTask: Task<Void, Never>?

    init(
        client: any DeviceClient, settings: AppSettings,
        targetDelay: Duration = .milliseconds(300), failureTime: Duration = .seconds(3)
    ) {
        self.client = client
        self.settings = settings
        login = LoginFlow(client: client)
        self.targetDelay = targetDelay
        self.failureTime = failureTime
        client.onEvent = { [weak self] in self?.receive($0) }
    }

    func start() { client.start() }
    func stop() { client.stop() }

    // MARK: What the screens show

    /// The AC's settings, with the user's newest changes on top.
    var state: ACState {
        var state = reported
        for change in sending { state.apply(change.changes) }
        if let chosenTarget { state.apply(Changes(on: true, target: chosenTarget)) }
        return state
    }

    /// Whether the controls do anything.
    var isReachable: Bool { connection == .connected && capabilities != nil }

    /// Off is also how the app looks while it can't reach the AC.
    var isOn: Bool { isReachable && state.on == true }

    var status: Status {
        switch connection {
        case .connecting: .connecting
        case .offline, .noAppliance: .offline
        case .loggedOut: .loggedOut
        case .connected where capabilities == nil: .connecting
        case .connected:
            if !sending.isEmpty || chosenTarget != nil { .syncing } else if showsFailure { .failed } else { .connected }
        }
    }

    /// The set temperature does nothing in Dry and Fan.
    var isTargetLocked: Bool { state.mode.map { !$0.usesTarget } ?? false }

    var limits: ClosedRange<Int> { settings.unit.limits(capabilities?.setRange ?? 61...86) }
    var shownTarget: Int? { state.target.map { settings.unit.shown(Double($0)) } }

    var shownRoomTemperature: Int? {
        guard isReachable, capabilities?.roomTemperature == true else { return nil }
        return state.roomTemperature.map(settings.unit.shown)
    }

    /// What the 3D model shows.
    var pictureState: ACModelState {
        let state = state
        let number = isTargetLocked ? shownRoomTemperature : shownTarget
        return ACModelState(
            unit: .init(applianceType: capabilities?.applianceType ?? "portable"), on: isOn,
            mode: state.mode.flatMap(Mode.allCases.firstIndex) ?? 0,
            fan: state.fan.flatMap(FanSpeed.allCases.firstIndex) ?? 0,
            swing: state.swing == true, display: number.map(String.init) ?? ""
        )
    }

    /// The number next to the menu bar icon.
    var menuBarTemperature: Int? { temperature(for: settings.menuBarDisplay) }

    /// The menu bar item in words, for VoiceOver. It has a number even when the icon is alone.
    var spokenMenuBarStatus: String {
        guard isReachable else { return statusText }
        let display = settings.menuBarDisplay == .iconOnly ? .auto : settings.menuBarDisplay
        let power = isOn ? "on" : "off"
        return temperature(for: display).map { "\($0) \(settings.unit.spokenName), \(power)" } ?? power
    }

    var statusText: String {
        switch status {
        case .connected: "Connected"
        case .syncing: "Syncing…"
        case .failed: "Couldn’t update"
        case .connecting: "Reconnecting…"
        case .offline: "Offline"
        case .loggedOut: "Logged out"
        }
    }

    private func temperature(for display: MenuBarDisplay) -> Int? {
        guard isReachable else { return nil }
        // Without a room sensor the set temperature is the only number there is
        let room = shownRoomTemperature ?? (isOn ? shownTarget : nil)
        return switch display {
        case .auto: isOn && !isTargetLocked ? shownTarget : room
        case .setTemperature: shownTarget
        case .roomTemperature: room
        case .iconOnly: nil
        }
    }

    /// The name the user gave the AC, or its model name.
    var deviceName: String {
        guard let device else { return "GE air conditioner" }
        return settings.customNames[device.id] ?? device.modelName
    }

    var isLoggedIn: Bool { account != nil && connection != .loggedOut }

    // MARK: What the controls do

    func reconnect() { Task { try? await client.send(.reconnect) } }
    func logOut() { Task { try? await client.send(.logout) } }

    func togglePower() { change(Changes(on: !isOn)) }

    func pick(_ mode: Mode) {
        guard isReachable else { return }
        if state.mode != mode { pickedMode = mode }
        change(Changes(mode: mode))
    }

    func pick(_ fan: FanSpeed) { change(Changes(fan: fan)) }

    func toggle(_ feature: Feature) {
        switch feature {
        case .sleep: change(Changes(sleep: state.sleep != true))
        case .swing: change(Changes(swing: state.swing != true))
        }
    }

    /// One step warmer (+1) or cooler (-1) in the shown unit.
    ///
    /// Only the last value of a quick series is sent, shortly after it ends.
    func stepTarget(by step: Int) -> StepResult {
        guard isReachable, let capabilities, let shownTarget, !isTargetLocked else { return .ignored }
        let limits = limits
        guard step > 0 ? shownTarget < limits.upperBound : shownTarget > limits.lowerBound else {
            return .atLimit
        }
        chosenTarget = settings.unit.fahrenheit(shownTarget + step, in: capabilities.setRange)
        sendTargetSoon()
        return .changed
    }

    /// While a button is held, nothing is sent.
    func holdTarget(_ holding: Bool) {
        isHolding = holding
        sendTargetSoon()
    }

    // MARK: Sending

    private func change(_ changes: Changes) {
        guard isReachable else { return }
        sendTarget()  // keep the user's order
        var changes = changes
        if changes.on == nil, !isOn { changes.on = true }
        send(changes)
    }

    private func sendTargetSoon() {
        targetTask?.cancel()
        targetTask = nil
        guard chosenTarget != nil, !isHolding else { return }
        targetTask = Task { [weak self, targetDelay] in
            try? await Task.sleep(for: targetDelay)
            if !Task.isCancelled { self?.sendTarget() }
        }
    }

    private func sendTarget() {
        targetTask?.cancel()
        targetTask = nil
        guard let target = chosenTarget else { return }
        chosenTarget = nil
        let isNew = state.target != target || !isOn
        if isNew { send(Changes(on: isOn ? nil : true, target: target)) }
    }

    private func send(_ changes: Changes) {
        nextID += 1
        let id = nextID
        sending.append((id, changes))
        Task {
            do {
                try await client.send(.set(changes))
            } catch {
                showFailure()
            }
            sending.removeAll { $0.id == id }
        }
    }

    private func showFailure() {
        showsFailure = true
        failureTask?.cancel()
        failureTask = Task { [weak self, failureTime] in
            try? await Task.sleep(for: failureTime)
            if !Task.isCancelled { self?.showsFailure = false }
        }
    }

    private func receive(_ event: DeviceEvent) {
        switch event {
        case .capabilities(let new):
            capabilities = new
            device = Device(id: new.applianceID, modelName: new.modelName, modelNumber: new.modelNumber)
        case .state(let new):
            if new.mode != pickedMode, sending.isEmpty { pickedMode = nil }
            reported = new
        case .connection(let new):
            connection = new
            if new != .connected { chosenTarget = nil }
            if new == .loggedOut {
                capabilities = nil
                reported = ACState()
            }
        case .account(let new): account = new
        case .needsCode: login.codeNeeded()
        }
    }
}

extension ACState {
    func isOn(_ feature: Feature) -> Bool {
        switch feature {
        case .sleep: sleep == true
        case .swing: swing == true
        }
    }

    mutating func apply(_ changes: Changes) {
        on = changes.on ?? on
        mode = changes.mode ?? mode
        fan = changes.fan ?? fan
        target = changes.target ?? target
        sleep = changes.sleep ?? sleep
        swing = changes.swing ?? swing
    }
}
