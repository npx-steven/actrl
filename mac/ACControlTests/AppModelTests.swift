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
        let settings = AppSettings(store: UserDefaults(suiteName: UUID().uuidString)!)
        settings.unit = unit
        let client = SimulatedClient(preset)
        client.answerTime = .milliseconds(40)
        let model = AppModel(
            client: client, settings: settings,
            targetDelay: .milliseconds(30), failureTime: .milliseconds(80)
        )
        model.start()
        return (client, model)
    }

    /// Waits for something that should happen soon.
    private func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
        #expect(condition(), sourceLocation: sourceLocation)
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
        client.refusal = "No"
        model.pick(.high)
        #expect(model.state.fan == .high)
        await eventually { model.status == .failed }
        #expect(model.state.fan == .auto)
        await eventually { model.status == .connected }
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
        client.refusal = "No"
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
        (.loggedOut, .loggedOut), (.noAppliance, .offline),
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

    // Settings

    @Test func settingsAreKept() {
        let name = UUID().uuidString
        let settings = AppSettings(store: UserDefaults(suiteName: name)!)
        settings.unit = .celsius
        settings.menuBarDisplay = .iconOnly
        let again = AppSettings(store: UserDefaults(suiteName: name)!)
        #expect(again.unit == .celsius)
        #expect(again.menuBarDisplay == .iconOnly)
        UserDefaults().removePersistentDomain(forName: name)
    }
}
