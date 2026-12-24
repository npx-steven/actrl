import Foundation
import Testing
@testable import ACControl

struct AppModelTests {
    private let client: SimulatedClient
    private let model: AppModel

    init() {
        (client, model) = Self.make(.full)
    }

    private static func make(
        _ preset: SimulatedClient.Preset, unit: TemperatureUnit = .fahrenheit
    ) -> (SimulatedClient, AppModel) {
        let settings = freshSettings()
        settings.unit = unit
        let client = SimulatedClient(preset)
        client.answerTime = .milliseconds(40)
        let model = AppModel(
            client: client, settings: settings,
            targetDelay: .milliseconds(30), failureTime: .milliseconds(300)
        )
        model.start()
        return (client, model)
    }

    // Changing settings

    @Test func aChangeShowsAtOnceAndThenSettles() async {
        model.pick(.heat)
        #expect(model.state.mode == .heat)
        #expect(model.status == .syncing)
        await eventually { model.status == .connected }
        #expect(model.state.mode == .heat)
        #expect(client.commands == [.set(Changes(mode: .heat))])
    }

    @Test func aRefusedChangeGoesBackAndSaysSo() async {
        client.refusal = .refused
        model.pick(.high)
        #expect(model.state.fan == .high)
        await eventually { model.status == .failed }
        #expect(model.state.fan == .auto)
        #expect(model.problem?.title == "Couldn’t set the fan to High")
        #expect(model.problem?.advice.contains("SmartHQ didn’t accept") == true)
        #expect(model.isReachable, "the controls keep working")
        await eventually { model.status == .connected }
        #expect(model.problem == nil, "it doesn't stay forever")
    }

    @Test func tryingAgainSendsTheSameChange() async {
        client.report { $0.on = false }
        client.refusal = .noAnswer
        model.pick(.dry)
        await eventually { model.problem != nil }
        #expect(!model.isOn)
        client.refusal = nil
        model.tryAgain()
        #expect(model.problem == nil && model.status == .syncing)
        await eventually { model.status == .connected }
        #expect(client.commands == Array(repeating: .set(Changes(on: true, mode: .dry)), count: 2))
        #expect(model.isOn && model.state.mode == .dry)
    }

    @Test func twoFailuresMakeOneMessage() async {
        client.refusal = .noAnswer
        model.pick(.dry)
        model.pick(.low)
        await eventually { client.commands.count == 2 && model.status == .failed }
        #expect(model.problem?.title == "Couldn’t update the AC")
        client.refusal = nil
        model.tryAgain()
        await eventually { model.status == .connected }
        #expect(model.state.mode == .dry && model.state.fan == .low)
    }

    @Test func turningOffAfterAFailureLeavesOnlyThat() async {
        client.refusal = .noAnswer
        model.pick(.dry)
        model.togglePower()
        await eventually { client.commands.count == 2 && model.status == .failed }
        #expect(model.problem?.title == "Couldn’t turn off the AC")
        client.refusal = nil
        model.tryAgain()
        await eventually { model.status == .connected }
        #expect(client.commands.last == .set(Changes(on: false)), "the helper refuses anything next to it")
        #expect(!model.isOn)
    }

    @Test func aFailedTemperatureIsLeftOutOfAModeWithoutOne() async {
        client.refusal = .noAnswer
        _ = model.stepTarget(by: 1)
        model.pick(.dry)  // sends the temperature first
        await eventually { client.commands.count == 2 && model.status == .failed }
        client.refusal = nil
        model.tryAgain()
        await eventually { model.status == .connected }
        #expect(client.commands.last == .set(Changes(mode: .dry)))
    }

    @Test func tryAgainWaitsForTheConnection() async {
        client.refusal = .unreachable
        model.pick(.dry)
        await eventually { model.status == .failed }
        #expect(model.canSolveProblem)
        client.connect(.connecting)
        #expect(model.problem?.title == "Couldn’t switch to Dry mode")
        #expect(!model.canSolveProblem, "pressing it would do nothing")
        client.connect(.offline)
        #expect(model.canSolveProblem, "now it connects again")
        client.connect(.connected)
        #expect(model.canSolveProblem)
        client.refusal = nil
        model.tryAgain()
        await eventually { model.status == .connected }
        #expect(model.state.mode == .dry)
    }

    @Test func aFailureCanBeClosedOrLeftBehind() async {
        client.refusal = .noAnswer
        model.pick(.dry)
        await eventually { model.problem?.canBeClosed == true }
        model.closeFailure()
        #expect(model.problem == nil && model.status == .connected)

        model.pick(.dry)
        await eventually { model.problem != nil }
        client.refusal = nil
        model.pick(.low)
        #expect(model.problem == nil, "the user went on")
        await eventually { model.status == .connected }
        #expect(model.state.mode == .cool && model.state.fan == .low)
    }

    @Test func aLateAnswerSolvesTheFailure() async {
        client.refusal = .noAnswer
        model.pick(.dry)
        await eventually { model.problem != nil }
        client.report { $0.roomTemperature = 75 }
        #expect(model.problem != nil)
        client.report { $0.mode = .dry }  // It did hear us, just late
        #expect(model.problem == nil)
    }

    @Test func anOlderReportDoesntUndoANewChange() async {
        model.pick(.high)
        client.report { $0.roomTemperature = 75 }  // still says the fan is on Auto
        #expect(model.state.fan == .high)
        #expect(model.shownRoomTemperature == 75)
        await eventually { model.status == .connected }
        #expect(model.state.fan == .high)
    }

    @Test func quickChangesKeepTheNewest() async {
        model.pick(.low)
        model.pick(.med)
        model.pick(.high)
        #expect(model.state.fan == .high)
        await eventually { model.status == .connected }
        #expect(model.state.fan == .high)
        #expect(client.commands.count == 3)
    }

    @Test func oneRefusalLeavesTheOtherChange() async {
        client.refusal = .refused
        model.pick(.dry)
        await eventually { client.commands.count == 1 }
        client.refusal = nil
        model.pick(.high)
        await eventually { client.commands.count == 2 && model.status != .syncing }
        #expect(model.state.mode == .cool)
        #expect(model.state.fan == .high)
    }

    @Test func remoteControlChangesShow() {
        client.report { $0.mode = .fan; $0.on = false }
        #expect(model.state.mode == .fan)
        #expect(!model.isOn)
        #expect(model.pickedMode == nil)
    }

    // Power

    @Test func usingAControlWhileOffTurnsItOn() async {
        client.report { $0.on = false }
        model.pick(.dry)
        #expect(model.isOn)
        await eventually { model.status == .connected }
        #expect(client.commands == [.set(Changes(on: true, mode: .dry))])
        model.togglePower()
        #expect(!model.isOn)
        await eventually { client.commands.last == .set(Changes(on: false)) }
    }

    @Test func aStepWhileOffTurnsItOn() async {
        client.report { $0.on = false }
        #expect(model.stepTarget(by: 1) == .changed)
        #expect(model.isOn)
        await eventually { client.commands == [.set(Changes(on: true, target: 71))] }
        await eventually { model.status == .connected }
        #expect(model.isOn)
    }

    @Test func featuresToggle() async {
        model.toggle(.swing)
        #expect(model.state.swing == true)
        await eventually { model.status == .connected }
        model.toggle(.swing)
        await eventually { model.status == .connected }
        #expect(client.commands == [.set(Changes(swing: true)), .set(Changes(swing: false))])
    }

    // Temperature

    @Test func aSeriesOfStepsSendsOnlyTheLast() async {
        for _ in 0..<5 { #expect(model.stepTarget(by: 1) == .changed) }
        #expect(model.shownTarget == 75)
        #expect(client.commands.isEmpty)
        #expect(model.status == .syncing)
        await eventually { model.status == .connected }
        #expect(client.commands == [.set(Changes(target: 75))])
    }

    @Test func nothingIsSentWhileHolding() async throws {
        model.holdTarget(true)
        for _ in 0..<3 { _ = model.stepTarget(by: -1) }
        try await Task.sleep(for: .milliseconds(90))
        #expect(client.commands.isEmpty)
        model.holdTarget(false)
        await eventually { client.commands == [.set(Changes(target: 67))] }
    }

    @Test func goingBackToTheSameTemperatureSendsNothing() async {
        _ = model.stepTarget(by: 1)
        _ = model.stepTarget(by: -1)
        #expect(model.status == .syncing)
        await eventually { model.status == .connected }
        #expect(client.commands.isEmpty)
    }

    @Test func aModeChangeSendsTheTemperatureFirst() async {
        _ = model.stepTarget(by: 1)
        model.pick(.dry)
        await eventually { model.status == .connected }
        #expect(client.commands == [.set(Changes(target: 71)), .set(Changes(mode: .dry))])
        #expect(model.isTargetLocked)
        #expect(model.stepTarget(by: 1) == .ignored)
        #expect(model.shownTarget == 71)
    }

    @Test func stopsAtTheLimitsWithoutTurningOn() async throws {
        client.report { $0.target = 86; $0.on = false }
        #expect(model.stepTarget(by: 1) == .atLimit)
        client.report { $0.target = 61 }
        #expect(model.stepTarget(by: -1) == .atLimit)
        try await Task.sleep(for: .milliseconds(60))
        #expect(client.commands.isEmpty)
        #expect(!model.isOn)
    }

    @Test func aTemperatureOutsideTheRangeComesBackInside() {
        client.report { $0.target = 90 }
        #expect(model.stepTarget(by: 1) == .atLimit)
        #expect(model.stepTarget(by: -1) == .changed)
        #expect(model.shownTarget == 86)
    }

    @Test func celsiusStepsSendFahrenheit() async {
        let (client, model) = Self.make(.full, unit: .celsius)
        #expect(model.shownTarget == 21)
        #expect(model.shownRoomTemperature == 23)
        _ = model.stepTarget(by: 1)
        #expect(model.shownTarget == 22)
        await eventually { model.status == .connected }
        #expect(client.commands == [.set(Changes(target: 72))])
        client.report { $0.target = 62 }
        _ = model.stepTarget(by: -1)
        await eventually { client.commands.last == .set(Changes(target: 61)) }
        #expect(model.stepTarget(by: -1) == .atLimit)
    }

    // Connection

    @Test(arguments: [
        (SimulatedClient.Preset.offline, AppModel.Status.offline), (.connecting, .connecting),
        (.loggedOut, .loggedOut), (.noAppliance, .offline), (.acOffline, .offline), (.stopped, .offline),
        (.loginExpired, .loggedOut),
    ])
    func nothingWorksWithoutAConnection(preset: SimulatedClient.Preset, status: AppModel.Status) async throws {
        let (client, model) = Self.make(preset)
        #expect(model.status == status)
        #expect(!model.isOn && !model.isReachable)
        #expect(model.menuBarTemperature == nil)
        model.togglePower()
        model.pick(.heat)
        model.pick(.low)
        model.toggle(.sleep)
        #expect(model.stepTarget(by: 1) == .ignored)
        try await Task.sleep(for: .milliseconds(60))
        #expect(client.commands.isEmpty)
        #expect(model.pickedMode == nil)
    }

    @Test func losingTheConnectionDropsAnUnsentTemperature() async throws {
        _ = model.stepTarget(by: 1)
        client.connect(.offline)
        try await Task.sleep(for: .milliseconds(60))
        #expect(client.commands.isEmpty)
        client.connect(.connected)
        #expect(model.shownTarget == 70)
        #expect(model.status == .connected)
    }

    @Test func loggingOutForgetsTheAC() {
        client.connect(.loggedOut)
        #expect(model.capabilities == nil)
        #expect(model.state == ACState())
    }

    // What the user is told

    @Test(arguments: [
        (SimulatedClient.Preset.full, nil), (.connecting, nil),
        (.offline, "Can’t reach SmartHQ"), (.acOffline, "The AC is offline"),
        (.stopped, "ACtrl isn’t working"), (.noAppliance, "No air conditioner found"),
        (.loggedOut, "Log in to control your AC"), (.loginExpired, "Log in to SmartHQ again"),
    ])
    func everyCauseHasItsOwnMessage(preset: SimulatedClient.Preset, title: String?) {
        let (_, model) = Self.make(preset)
        #expect(model.problem?.title == title)
        #expect(model.problem?.canBeClosed != true, "closing it would solve nothing")
        let isLoggedOut = model.connection == .loggedOut
        #expect(model.problem.map { $0.action == .logIn } ?? isLoggedOut == isLoggedOut)
        if let title { #expect(model.spokenMenuBarStatus == title) }
    }

    @Test func aMacWithoutANetworkIsToldSo() async {
        let (client, model) = Self.make(.offline)
        model.networkChanged(isOnline: false)
        #expect(model.problem?.title == "Your Mac is offline")
        #expect(model.problem?.action == .openNetworkSettings)
        model.networkChanged(isOnline: true)
        await eventually { model.connection == .connected }
        #expect(client.commands == [.reconnect], "it doesn't wait for the helper's next try")
        #expect(model.problem == nil)
    }

    @Test func aNetworkChangeLeavesAWorkingConnectionAlone() async {
        model.networkChanged(isOnline: true)
        model.networkChanged(isOnline: false)
        #expect(model.problem == nil, "the connection may survive it")
        client.refusal = .noAnswer
        model.pick(.dry)
        await eventually { model.problem != nil }
        #expect(model.problem?.advice.contains("isn’t connected to the internet") == true)
        model.networkChanged(isOnline: true)
        await wait(60)
        #expect(!client.commands.contains(.reconnect))
    }

    @Test func aLostConnectionComesBeforeAFailure() async {
        client.refusal = .unreachable
        model.pick(.dry)
        await eventually { model.status == .failed }
        client.connect(.acOffline)
        #expect(model.problem?.title == "The AC is offline")
        client.connect(.connected)
        #expect(model.problem?.title == "Couldn’t switch to Dry mode")
        client.connect(.loggedOut)
        client.connect(.connected)
        #expect(model.problem == nil, "that was about another login")
    }

    @Test func messagesNameTheChange() {
        func title(_ changes: Changes, _ unit: TemperatureUnit = .fahrenheit) -> String {
            Problem(changes, failedBecause: .noAnswer, unit: unit, isMacOnline: true).title
        }
        #expect(title(Changes(on: true)) == "Couldn’t turn on the AC")
        #expect(title(Changes(on: false)) == "Couldn’t turn off the AC")
        #expect(title(Changes(on: true, target: 72)) == "Couldn’t set 72°F")
        #expect(title(Changes(target: 72), .celsius) == "Couldn’t set 22°C")
        #expect(title(Changes(sleep: false)) == "Couldn’t turn off Sleep")
        #expect(title(Changes(mode: .fan)) == "Couldn’t switch to Fan mode")
    }

    // Menu bar

    @Test func menuBarAuto() {
        #expect(model.menuBarTemperature == 70)
        client.report { $0.mode = .heat }
        #expect(model.menuBarTemperature == 70)
        client.report { $0.mode = .dry }
        #expect(model.menuBarTemperature == 73)
        client.report { $0.mode = .cool; $0.on = false }
        #expect(model.menuBarTemperature == 73)
        model.settings.unit = .celsius
        #expect(model.menuBarTemperature == 23)
    }

    @Test func menuBarChoices() {
        client.report { $0.on = false }
        model.settings.menuBarDisplay = .setTemperature
        #expect(model.menuBarTemperature == 70)
        model.settings.menuBarDisplay = .roomTemperature
        #expect(model.menuBarTemperature == 73)
        model.settings.menuBarDisplay = .iconOnly
        #expect(model.menuBarTemperature == nil)
    }

    @Test func menuBarWithoutARoomSensor() {
        let (client, model) = Self.make(.noRoom)
        for display in [MenuBarDisplay.auto, .roomTemperature] {
            model.settings.menuBarDisplay = display
            client.report { $0.on = true }
            #expect(model.menuBarTemperature == 70)
            client.report { $0.on = false }
            #expect(model.menuBarTemperature == nil)
        }
    }
}
