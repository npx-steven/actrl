import AppKit
import Carbon.HIToolbox
import ServiceManagement
import Testing
@testable import ACControl

struct AppSettingsTests {
    @Test func choicesAreKept() {
        let store = MemoryStore()
        let settings = AppSettings(store: store)
        #expect(settings.menuBarDisplay == .auto && settings.pane == .general)
        #expect(settings.notifiesFilter && settings.notifiesConnection && !settings.notifiesTarget)
        settings.unit = .celsius
        settings.menuBarDisplay = .iconOnly
        settings.pane = .device
        settings.notifiesConnection = false
        settings.notifiesTarget = true
        settings.rename(Device(id: "A", modelName: "Model"), to: " Bedroom ")
        let again = AppSettings(store: store)
        #expect(again.unit == .celsius && again.menuBarDisplay == .iconOnly && again.pane == .device)
        #expect(!again.notifiesConnection && again.notifiesTarget)
        #expect(again.customNames == ["A": "Bedroom"])
    }

    @Test func eachACHasItsOwnName() {
        let settings = freshSettings()
        let model = AppModel(client: SimulatedClient(.portable), settings: settings)
        #expect(model.deviceName == "GE air conditioner")
        model.start()
        #expect(model.deviceName == "GE Profile Portable AC")
        settings.rename(Device(id: "another", modelName: "Model"), to: "Office")
        #expect(model.deviceName == "GE Profile Portable AC")
        settings.rename(model.device!, to: "Bedroom")
        #expect(model.deviceName == "Bedroom")
        for original in ["", "   ", "GE Profile Portable AC "] {
            settings.rename(model.device!, to: "Bedroom")
            settings.rename(model.device!, to: original)
            #expect(model.deviceName == "GE Profile Portable AC")
        }
    }
}

struct LoginTests {
    private let client = SimulatedClient(.loggedOut)
    private let model: AppModel
    private var login: LoginFlow { model.login }

    init() {
        client.answerTime = .milliseconds(20)
        model = AppModel(client: client, settings: freshSettings())
        model.start()
    }

    private func enter(password: String = "right") {
        login.open(account: nil)
        login.email = " me@example.com "
        login.password = password
        login.region = "EU"
        login.next()
    }

    @Test func logsInWithACode() async {
        login.open(account: nil)
        #expect(login.step == .details && !login.canContinue)
        enter()
        #expect(login.isWorking && !login.canContinue)
        await eventually { login.step == .code }
        #expect(!login.isWorking && !model.isLoggedIn)
        login.code = "123456"
        login.next()
        await eventually { login.step == nil }
        #expect(model.isLoggedIn && model.isReachable)
        #expect(model.account == Account(email: "me@example.com", region: "EU"))
        #expect(login.password.isEmpty && login.code.isEmpty)
        #expect(client.commands == [
            .login(email: "me@example.com", password: "right", region: "EU"), .loginCode("123456"),
        ])
    }

    @Test func aWrongPasswordCanBeCorrected() async {
        enter(password: "wrong")
        await eventually { login.error != nil }
        #expect(login.error?.contains("Check the email, the password and the region") == true)
        #expect(login.step == .details && login.canContinue)
        login.password = "right"
        login.next()
        #expect(login.error == nil)
        await eventually { login.step == .code }
        login.cancel()
    }

    @Test func aWrongCodeCanBeTypedAgain() async {
        enter()
        await eventually { login.step == .code }
        login.code = "000000"
        login.next()
        await eventually { login.error != nil }
        #expect(login.step == .code && login.code == "000000" && !login.isWorking)
        login.code = "123456"
        login.next()
        await eventually { login.step == nil }
        #expect(model.isLoggedIn)
    }

    @Test func cancellingForgetsThePassword() async {
        enter()
        await eventually { login.step == .code }
        login.cancel()
        #expect(login.step == nil && login.password.isEmpty)
        await eventually { client.commands.last == .cancelLogin }
        await wait(80)
        #expect(login.step == nil && login.error == nil && !model.isLoggedIn)
    }

    @Test func aLateCodeRequestDoesntOpenTheSheet() {
        login.codeNeeded()
        #expect(login.step == nil)
    }

    @Test func logsOutAndReconnects() async {
        let client = SimulatedClient(.portable)
        client.answerTime = .milliseconds(30)
        let model = AppModel(client: client, settings: freshSettings())
        model.start()
        model.reconnect()
        await eventually { model.connection == .connecting }
        await eventually { model.connection == .connected }
        model.logOut()
        await eventually { !model.isLoggedIn }
        #expect(model.status == .loggedOut)
        #expect(model.deviceName == "GE Profile Portable AC")
    }

    @Test func aFailedLogOutSaysSoAndCanBeTriedAgain() async {
        let client = SimulatedClient(.portable)
        client.answerTime = .milliseconds(30)
        let model = AppModel(client: client, settings: freshSettings())
        model.start()
        client.refusal = .keychain
        model.logOut()
        await eventually { model.logOutProblem != nil }
        #expect(model.logOutProblem?.advice.contains("Keychain") == true)
        #expect(model.isLoggedIn && model.status == .connected)
        client.refusal = nil
        model.logOut()
        #expect(model.logOutProblem == nil)
        await eventually { !model.isLoggedIn }
        #expect(model.logOutProblem == nil)
    }
}

struct LoginItemTests {
    @Test func followsMacOS() {
        let service = SimulatedLoginItem()
        let item = LoginItem(service: service)
        #expect(!item.isOn)
        service.next = .requiresApproval
        item.isOn = true
        #expect(item.isOn && item.needsApproval)
        service.status = .enabled  // approved in System Settings
        item.refresh()
        #expect(item.isOn && !item.needsApproval)
        item.isOn = false
        #expect(service.status == .notRegistered)
    }

    @Test func aRefusedChangeSaysSo() {
        let service = SimulatedLoginItem(.enabled), item = LoginItem(service: service)
        service.refuses = true
        item.isOn = false
        #expect(item.didFail && item.isOn, "the switch goes back")
        item.refresh()
        #expect(item.didFail)
        service.status = .notRegistered  // changed in System Settings instead
        item.refresh()
        #expect(!item.didFail && !item.isOn)
        item.isOn = true
        #expect(item.didFail)
        service.refuses = false
        item.isOn = true
        #expect(!item.didFail && item.isOn)
    }

    @Test func turnsOnOnlyAtTheFirstLaunch() {
        let store = freshSettings().store, service = SimulatedLoginItem()
        let item = LoginItem(service: service)
        item.turnOnAtFirstLaunch(store)
        #expect(item.isOn)
        item.isOn = false
        item.turnOnAtFirstLaunch(store)
        #expect(!item.isOn)
    }
}

struct ShortcutTests {
    private final class Keys {
        var registered: [String] = []
        var taken: Set<String> = []
    }
    private final class Registration {
        let end: () -> Void
        init(end: @escaping () -> Void) { self.end = end }
        isolated deinit { end() }
    }

    private let store = freshSettings().store
    private let keys = Keys()

    private func recorder() -> ShortcutRecorder {
        ShortcutRecorder(store: store) { [keys] shortcut in
            guard !keys.taken.contains(shortcut.text) else { return nil }
            keys.registered.append(shortcut.text)
            return Registration { keys.registered.removeAll { $0 == shortcut.text } }
        }
    }

    private func press(_ code: Int, _ flags: NSEvent.ModifierFlags = [], _ characters: String = "a") -> NSEvent {
        NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: 0, context: nil,
            characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: UInt16(code)
        )!
    }

    @Test func recordsKeepsAndClears() {
        let recorder = recorder()
        recorder.start()
        recorder.type(press(kVK_ANSI_A))
        recorder.type(press(kVK_ANSI_A, .shift))
        #expect(recorder.isRecording && recorder.shortcut == nil)
        recorder.type(press(kVK_ANSI_A, [.control, .option]))
        #expect(!recorder.isRecording)
        #expect(recorder.shortcut?.text == "⌃⌥A" && recorder.shortcut?.spoken == "Control Option A")
        #expect(keys.registered == ["⌃⌥A"])

        let again = self.recorder()
        #expect(again.shortcut == recorder.shortcut)
        recorder.clear()
        #expect(recorder.shortcut == nil && store.data(forKey: "shortcut") == nil)
    }

    @Test func escapeKeepsTheOldOne() {
        let recorder = recorder()
        recorder.start()
        recorder.type(press(kVK_Space, .command, " "))
        #expect(recorder.shortcut?.text == "⌘Space")
        recorder.start()
        #expect(keys.registered.isEmpty, "typing it now must not open the popover")
        recorder.type(press(kVK_Escape))
        #expect(!recorder.isRecording && recorder.shortcut?.text == "⌘Space")
        #expect(keys.registered == ["⌘Space"])
    }

    @Test func aTakenOneKeepsTheOldOne() {
        keys.taken = ["⌘F5"]
        let recorder = recorder()
        recorder.start()
        recorder.type(press(kVK_F6, .control))
        recorder.start()
        recorder.type(press(kVK_F5, .command))
        #expect(recorder.isTaken && !recorder.isRecording)
        #expect(recorder.shortcut?.text == "⌃F6" && keys.registered == ["⌃F6"])
        recorder.start()
        #expect(!recorder.isTaken)
        recorder.cancel()
    }

    @Test func aSavedOneThatIsTakenSaysSoAndIsTriedAgain() {
        let first = recorder()
        first.start()
        first.type(press(kVK_F6, .control))
        #expect(!first.isBlocked)
        first.clear()
        #expect(!first.isBlocked, "without a shortcut nothing is wrong")
        first.start()
        first.type(press(kVK_F6, .control))

        // Another app takes it before the next launch
        keys.taken = ["⌃F6"]
        keys.registered = []
        let recorder = recorder()
        #expect(recorder.isBlocked && recorder.shortcut?.text == "⌃F6")
        recorder.start()
        #expect(!recorder.isBlocked, "while recording, the old one doesn't matter")
        recorder.cancel()
        #expect(recorder.isBlocked)

        // Then that app quits
        keys.taken = []
        recorder.refresh()
        #expect(!recorder.isBlocked && keys.registered == ["⌃F6"])
        recorder.refresh()
        #expect(keys.registered == ["⌃F6"], "one that works is left alone")
        recorder.start()
        recorder.refresh()
        #expect(keys.registered.isEmpty, "typing it now must not open the popover")
        recorder.cancel()
    }

    @Test func showsModifiersInMacOrder() {
        let shortcut = Shortcut(press(kVK_LeftArrow, [.command, .shift, .option, .control]))
        #expect(shortcut?.text == "⌃⌥⇧⌘←")
        #expect(shortcut?.spoken == "Control Option Shift Command Left Arrow")
        #expect(shortcut?.carbonModifiers == UInt32(controlKey | optionKey | shiftKey | cmdKey))
    }

    @Test func macOSShortcutsCanBeRead() {
        // Nothing uses this one
        #expect(Shortcut(press(kVK_F19, [.control, .option, .shift, .command]))?.isUsedByMacOS == false)
    }
}

struct NotifierTests {
    private final class Center: NotificationCenterService {
        var current = NotificationPermission.allowed
        var answer = NotificationPermission.allowed
        var asked = 0
        var posts: [String] = []
        func permission() async -> NotificationPermission { current }
        func ask() async -> NotificationPermission {
            asked += 1
            current = answer
            return answer
        }
        func post(title: String, body: String) async { posts.append("\(title) | \(body)") }
    }

    private let client = SimulatedClient(.full)
    private let center = Center()
    private let model: AppModel
    private let notifier: Notifier

    init() {
        client.answerTime = .milliseconds(10)
        model = AppModel(client: client, settings: freshSettings())
        model.settings.notifiesTarget = true
        notifier = Notifier(model: model, center: center, outageDelay: .milliseconds(60))
        model.start()
        notifier.update()
    }

    private func connect(_ connection: Connection) {
        client.connect(connection)
        notifier.update()
    }

    private func report(_ change: (inout ACState) -> Void) {
        client.report(change)
        notifier.update()
    }

    @Test func anOutageIsToldOnce() async {
        connect(.connecting)
        connect(.offline)
        notifier.update()
        await eventually { center.posts == ["Connection lost | Your Mac can’t reach GE Profile Portable AC. Check your internet connection. If it works, GE’s service may be down."] }
        connect(.connecting)
        connect(.offline)
        await wait(120)
        #expect(center.posts.count == 1)
        connect(.connected)
        connect(.offline)
        await eventually { center.posts.count == 2 }
    }

    @Test func shortOutagesAndLogoutsAreQuiet() async {
        connect(.offline)
        connect(.connected)
        await wait(120)
        connect(.offline)
        connect(.loggedOut)
        connect(.offline)
        await wait(120)
        #expect(center.posts.isEmpty)
    }

    @Test func switchedOffIsQuiet() async {
        model.settings.notifiesConnection = false
        model.settings.notifiesTarget = false
        connect(.offline)
        await wait(120)
        connect(.connected)
        report { $0.roomTemperature = 60 }
        await wait(40)
        #expect(center.posts.isEmpty && center.asked == 0)
    }

    @Test func theRoomReachingItsTargetIsToldOnce() async {
        report { $0.roomTemperature = 70 }
        await eventually { center.posts == ["Room reached 70°F | GE Profile Portable AC has reached your set temperature."] }
        report { $0.roomTemperature = 71 }
        report { $0.roomTemperature = 70 }
        await wait(40)
        #expect(center.posts.count == 1)
        report { $0.roomTemperature = 72 }
        report { $0.roomTemperature = 69 }
        await eventually { center.posts.count == 2 }
    }

    @Test func onlyTheRoomCounts() async {
        report { $0.target = 80 }  // the user moved the target
        report { $0.mode = .dry; $0.roomTemperature = 50 }
        report { $0.mode = .cool; $0.on = false }
        await wait(40)
        #expect(center.posts.isEmpty)
        report { $0.on = true; $0.mode = .heat; $0.target = 75; $0.roomTemperature = 70 }
        report { $0.roomTemperature = 75 }
        await eventually { center.posts.count == 1 }
    }

    @Test func aDueFilterIsToldOnceEvenAfterARestart() async {
        let client = SimulatedClient(.filter)
        let model = AppModel(client: client, settings: freshSettings())
        for _ in 0..<2 {
            let notifier = Notifier(model: model, center: center)
            model.start()
            client.report { $0.filterDue = true }
            notifier.update()
            await wait(40)
        }
        #expect(center.posts == ["Filter needs cleaning | Clean the filter on GE Profile Portable AC."])
    }

    @Test func asksOnceAndRespectsTheAnswer() async {
        center.current = .notAsked
        center.answer = .denied
        connect(.offline)
        await eventually { center.asked == 1 }
        await wait(40)
        #expect(center.posts.isEmpty && notifier.isBlocked)
        await notifier.askIfNeeded()
        #expect(center.asked == 1)
    }
}
