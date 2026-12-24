import Foundation
import Observation

/// What every screen reads from, and the only thing that changes the AC.
///
/// A change shows at once. It stays on top of the AC's own reports until the AC accepts it, and
/// disappears if the AC refuses, which brings back the real value. The property `state` puts the
/// two together.
@Observable
final class AppModel {
    /// What the popover says about the connection.
    ///
    /// - `connected`: All is well.
    /// - `syncing`: A change is on its way to the AC.
    /// - `failed`: The last change didn't work. See ``AppModel/problem``.
    /// - `connecting`, `offline`, `loggedOut`: The controls don't work now.
    enum Status: Equatable {
        case connected, syncing, failed, connecting, offline, loggedOut
    }

    /// What became of a press on − or +.
    ///
    /// - `changed`: The temperature moved.
    /// - `atLimit`: It is already at the AC's lowest or highest temperature.
    /// - `ignored`: There is no temperature to change now.
    enum StepResult {
        case changed, atLimit, ignored
    }

    /// The app's own choices.
    let settings: AppSettings
    /// Logging in to SmartHQ.
    let login: LoginFlow
    /// What the AC can do, or nil while that isn't known.
    private(set) var capabilities: Capabilities?
    /// Whether the AC can be reached.
    private(set) var connection = Connection.connecting
    /// Who is logged in, or nil.
    private(set) var account: Account?

    /// Why logging out didn't work, or nil.
    ///
    /// It stays until the user tries again or the login ends in another way.
    private(set) var logOutProblem: Problem?

    /// The AC as Settings shows it.
    ///
    /// It stays known after logging out.
    private(set) var device: Device?

    /// The mode the user just picked, to play its icon's animation.
    ///
    /// Changes from elsewhere, such as the remote control, don't set it.
    private(set) var pickedMode: Mode?

    /// What the AC last said about itself.
    private var reported = ACState()
    /// The changes the AC hasn't accepted yet, oldest first.
    private var sending: [(id: Int, changes: Changes)] = []
    /// The set temperature in °F that shows already but isn't sent yet.
    private var chosenTarget: Int?
    /// The changes that didn't work, until the user tries again, closes the message or goes on.
    private var failure: Failure?
    /// Whether this Mac has a network.
    private var isMacOnline = true

    /// Changes that didn't work.
    private struct Failure {
        /// What the user wanted.
        var changes: Changes
        /// What to tell about it.
        var problem: Problem
    }

    /// The way to the AC.
    @ObservationIgnored private let client: any DeviceClient
    /// How long the temperature must stay the same before it is sent.
    @ObservationIgnored private let targetDelay: Duration
    /// How long the popover says that a change failed, unless the user closes the message.
    @ObservationIgnored private let failureTime: Duration
    /// The number for the last change, to find it again in ``sending``.
    @ObservationIgnored private var nextID = 0
    /// Whether the user is holding − or + down.
    @ObservationIgnored private var isHolding = false
    /// The wait before the chosen temperature is sent.
    @ObservationIgnored private var targetTask: Task<Void, Never>?
    /// The wait before the failure disappears.
    @ObservationIgnored private var failureTask: Task<Void, Never>?

    /// Creates the model without connecting.
    ///
    /// See ``start()``.
    ///
    /// - Parameters:
    ///   - client: The way to the AC.
    ///   - settings: The app's own choices.
    ///   - targetDelay: How long the temperature must stay the same before it is sent.
    ///   - failureTime: How long the popover says that a change failed. Long enough to read it at
    ///     leisure, but not so long that it is about yesterday.
    init(
        client: any DeviceClient, settings: AppSettings,
        targetDelay: Duration = .milliseconds(300), failureTime: Duration = .seconds(600)
    ) {
        self.client = client
        self.settings = settings
        login = LoginFlow(client: client)
        self.targetDelay = targetDelay
        self.failureTime = failureTime
        client.onEvent = { [weak self] in self?.receive($0) }
    }

    /// Connects to the AC.
    func start() { client.start() }
    /// Disconnects from the AC, when the app quits.
    func stop() { client.stop() }

    // MARK: What the screens show

    /// The AC's settings, with the user's newest changes on top.
    ///
    /// Everything on screen comes from here, so a control moves without waiting for the AC.
    var state: ACState {
        var state = reported
        for change in sending { state.apply(change.changes) }
        // Choosing a temperature also turns the AC on.
        if let chosenTarget { state.apply(Changes(on: true, target: chosenTarget)) }
        return state
    }

    /// Whether the controls do anything.
    var isReachable: Bool { connection == .connected && capabilities != nil }

    /// Whether the AC is on.
    ///
    /// Off is also how the app looks while it can't reach the AC.
    var isOn: Bool { isReachable && state.on == true }

    /// What the popover says about the connection.
    var status: Status {
        switch connection {
        case .connecting: .connecting
        case .offline, .acOffline, .stopped, .noAppliance: .offline
        case .loggedOut: .loggedOut
        case .connected where capabilities == nil: .connecting
        case .connected:
            if !sending.isEmpty || chosenTarget != nil { .syncing } else if failure != nil { .failed } else { .connected }
        }
    }

    /// What is wrong now, or nil if all is well.
    ///
    /// Without a connection nothing else matters, so that comes first.
    var problem: Problem? { connectionProblem ?? failure?.problem }

    /// Why the AC can't be controlled now, or nil if it can or the app is still trying.
    var connectionProblem: Problem? { Problem(connection, account: account, isMacOnline: isMacOnline) }

    /// Whether the button of ``problem`` does something now.
    ///
    /// A change can't be sent again while the app is still connecting.
    var canSolveProblem: Bool { connectionProblem != nil || isReachable }

    /// Whether the set temperature does nothing, as in Dry and Fan.
    var isTargetLocked: Bool { state.mode.map { !$0.usesTarget } ?? false }

    /// The lowest and highest temperature to show, in the user's unit.
    var limits: ClosedRange<Int> { settings.unit.limits(capabilities?.setRange ?? 61...86) }
    /// The set temperature in the user's unit, or nil if it isn't known.
    var shownTarget: Int? { state.target.map { settings.unit.shown(Double($0)) } }

    /// The room's temperature in the user's unit, or nil if it isn't known.
    var shownRoomTemperature: Int? {
        guard isReachable, capabilities?.roomTemperature == true else { return nil }
        return state.roomTemperature.map(settings.unit.shown)
    }

    /// What the 3D model shows.
    ///
    /// The number on its display is the set temperature, or the room's in Dry and Fan.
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

    /// The number next to the menu bar icon, or nil for just the icon.
    var menuBarTemperature: Int? { temperature(for: settings.menuBarDisplay) }

    /// The menu bar item in words, for VoiceOver.
    ///
    /// It includes a number even when the user chose to see only the icon.
    var spokenMenuBarStatus: String {
        guard isReachable else { return connectionProblem?.title ?? statusText }
        let display = settings.menuBarDisplay == .iconOnly ? .auto : settings.menuBarDisplay
        let power = isOn ? "on" : "off"
        return temperature(for: display).map { "\($0) \(settings.unit.spokenName), \(power)" } ?? power
    }

    /// The status in words, for the bottom of the popover.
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

    /// Picks the number to show next to the menu bar icon.
    ///
    /// On Auto, that is the set temperature while the AC heats or cools, and the room's otherwise.
    ///
    /// - Parameter display: The user's choice.
    /// - Returns: The number in the user's unit, or nil for none.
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

    /// Whether someone is logged in and GE accepts the login.
    var isLoggedIn: Bool { account != nil && connection != .loggedOut }

    // MARK: What the controls do

    /// Connects again.
    ///
    /// The result shows in ``connection``, so an error needs no other message.
    func reconnect() {
        // A helper that stopped can't take the command, but it connects when it starts.
        if connection == .stopped { return client.start() }
        Task { try? await client.send(.reconnect) }
    }

    /// Tries again what didn't work: connecting, or else the last change.
    func tryAgain() {
        if connectionProblem != nil {
            reconnect()
        } else if let failure {
            change(failure.changes)
        }
    }

    /// Stops saying that a change failed.
    func closeFailure() {
        failureTask?.cancel()
        failure = nil
    }

    /// Takes note of this Mac's network, and connects as soon as it is back.
    ///
    /// The helper would try again too, but only after a while.
    ///
    /// - Parameter isOnline: Whether this Mac has a network now.
    func networkChanged(isOnline: Bool) {
        let isBack = isOnline && !isMacOnline
        isMacOnline = isOnline
        if isBack, connection == .offline || connection == .connecting { reconnect() }
    }

    /// Forgets the SmartHQ account.
    ///
    /// The result shows in ``connection``, or in ``logOutProblem`` if it didn't work.
    func logOut() {
        logOutProblem = nil
        Task {
            do {
                try await client.send(.logout)
            } catch {
                logOutProblem = Problem(logOutFailedBecause: (error as? DeviceError)?.reason ?? .other)
            }
        }
    }

    /// Turns the AC on or off.
    func togglePower() { change(Changes(on: !isOn)) }

    /// Changes the mode.
    ///
    /// - Parameter mode: The new mode.
    func pick(_ mode: Mode) {
        guard isReachable else { return }
        if state.mode != mode { pickedMode = mode }
        change(Changes(mode: mode))
    }

    /// Changes the fan speed.
    ///
    /// - Parameter fan: The new speed.
    func pick(_ fan: FanSpeed) { change(Changes(fan: fan)) }

    /// Turns a feature on or off.
    ///
    /// - Parameter feature: The feature to change.
    func toggle(_ feature: Feature) {
        switch feature {
        case .sleep: change(Changes(sleep: state.sleep != true))
        case .swing: change(Changes(swing: state.swing != true))
        }
    }

    /// Makes the set temperature one step warmer or cooler.
    ///
    /// The number changes at once. Only the last one of a quick series is sent, shortly after the
    /// series ends.
    ///
    /// - Parameter step: +1 for warmer or -1 for cooler, in the user's unit.
    /// - Returns: Whether the temperature moved.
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

    /// Waits with sending while the user holds − or + down.
    ///
    /// - Parameter holding: True when the button goes down, false when it comes up.
    func holdTarget(_ holding: Bool) {
        isHolding = holding
        sendTargetSoon()
    }

    // MARK: Sending

    /// Sends a change from one of the controls.
    ///
    /// Using any control while the AC is off also turns it on.
    ///
    /// - Parameter changes: What to change.
    private func change(_ changes: Changes) {
        guard isReachable else { return }
        // A temperature chosen just before goes first, to keep the user's order.
        sendTarget()
        var changes = changes
        if changes.on == nil, !isOn { changes.on = true }
        send(changes)
    }

    /// Sends the chosen temperature after a short wait.
    ///
    /// Each new step starts the wait again.
    private func sendTargetSoon() {
        targetTask?.cancel()
        targetTask = nil
        guard chosenTarget != nil, !isHolding else { return }
        targetTask = Task { [weak self, targetDelay] in
            try? await Task.sleep(for: targetDelay)
            if !Task.isCancelled { self?.sendTarget() }
        }
    }

    /// Sends the chosen temperature now, if there is one.
    private func sendTarget() {
        targetTask?.cancel()
        targetTask = nil
        guard let target = chosenTarget else { return }
        chosenTarget = nil
        // The steps may have ended where they began. Then there is nothing to send.
        let isNew = state.target != target || !isOn
        if isNew { send(Changes(on: isOn ? nil : true, target: target)) }
    }

    /// Sends a change and keeps it on screen until the AC answers.
    ///
    /// The helper sends the new state before its answer, so the old value doesn't flash in between.
    ///
    /// - Parameter changes: What to change.
    private func send(_ changes: Changes) {
        closeFailure()  // The user goes on, so the old message is in the way.
        nextID += 1
        let id = nextID
        sending.append((id, changes))
        Task {
            do {
                try await client.send(.set(changes))
            } catch {
                showFailure(changes, (error as? DeviceError)?.reason ?? .other)
            }
            sending.removeAll { $0.id == id }
        }
    }

    /// Says that a change failed.
    ///
    /// If another one failed just before, the message is about both.
    ///
    /// - Parameters:
    ///   - changes: What the user wanted.
    ///   - reason: Why it failed.
    private func showFailure(_ changes: Changes, _ reason: DeviceError.Reason) {
        let changes = failure?.changes.merging(changes) ?? changes
        // The AC may have done it after all, just too late for the helper.
        guard !reported.has(changes) else { return closeFailure() }
        failure = Failure(changes: changes, problem: Problem(
            changes, failedBecause: reason, unit: settings.unit, isMacOnline: isMacOnline
        ))
        failureTask?.cancel()
        failureTask = Task { [weak self, failureTime] in
            try? await Task.sleep(for: failureTime)
            if !Task.isCancelled { self?.failure = nil }
        }
    }

    /// Stores an update from the AC.
    ///
    /// - Parameter event: The update.
    private func receive(_ event: DeviceEvent) {
        switch event {
        case .capabilities(let new):
            capabilities = new
            device = Device(id: new.applianceID, modelName: new.modelName, modelNumber: new.modelNumber)
        case .state(let new):
            // Another mode won, for example from the remote control.
            if new.mode != pickedMode, sending.isEmpty { pickedMode = nil }
            reported = new
            if let failure, new.has(failure.changes) { closeFailure() }
        case .connection(let new):
            connection = new
            // A temperature that wasn't sent must not surprise anyone later.
            if new != .connected { chosenTarget = nil }
            if new == .loggedOut {
                capabilities = nil
                reported = ACState()
                closeFailure()
                logOutProblem = nil
            }
        case .account(let new): account = new
        case .needsCode: login.codeNeeded()
        }
    }
}

extension ACState {
    /// Whether a feature is on.
    ///
    /// One the AC hasn't mentioned counts as off.
    ///
    /// - Parameter feature: The feature to look at.
    /// - Returns: True if it is on.
    func isOn(_ feature: Feature) -> Bool {
        switch feature {
        case .sleep: sleep == true
        case .swing: swing == true
        }
    }

    /// Whether these changes would make no difference.
    ///
    /// - Parameter changes: The values to compare. Nil ones don't count.
    /// - Returns: True if this state has them all.
    func has(_ changes: Changes) -> Bool {
        var changed = self
        changed.apply(changes)
        return changed == self
    }

    /// Puts changes on top of this state.
    ///
    /// - Parameter changes: The new values. Nil ones change nothing.
    mutating func apply(_ changes: Changes) {
        on = changes.on ?? on
        mode = changes.mode ?? mode
        fan = changes.fan ?? fan
        target = changes.target ?? target
        sleep = changes.sleep ?? sleep
        swing = changes.swing ?? swing
    }
}

private extension Changes {
    /// Combines two changes into one that the AC can make.
    ///
    /// Turning the AC off leaves nothing else to change. A mode without a set temperature, such as
    /// Dry, leaves out the temperature.
    ///
    /// - Parameter newer: The later one, which wins where both have a value.
    /// - Returns: Both in one.
    func merging(_ newer: Changes) -> Changes {
        if newer.on == false { return newer }
        let mode = newer.mode ?? mode
        return Changes(
            on: newer.on ?? on, mode: mode, fan: newer.fan ?? fan,
            target: mode?.usesTarget == false ? nil : newer.target ?? target,
            sleep: newer.sleep ?? sleep, swing: newer.swing ?? swing
        )
    }
}
