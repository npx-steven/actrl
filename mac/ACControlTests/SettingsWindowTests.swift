import AppKit
import ServiceManagement
import SwiftUI
import Testing
@testable import ACControl

/// Shows the real Settings window for a moment, and saves pictures of it when
/// TEST_RUNNER_SNAPSHOTS names a folder.
extension OnScreenTests { @Suite struct SettingsWindowTests {
    private final class Center: NotificationCenterService {
        var current = NotificationPermission.allowed
        func permission() async -> NotificationPermission { current }
        func ask() async -> NotificationPermission { current }
        func post(title: String, body: String) async {}
    }

    private func save(_ window: NSWindow, _ name: String) throws {
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
        let view = try #require(window.contentView?.superview)
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        try bitmap.representation(using: .png, properties: [:])?
            .write(to: URL(filePath: folder).appending(path: "settings-\(name).png"))
    }

    /// What the "Log In…" button in the popover does, also when Settings was never open.
    @Test func theLoginOpensTogetherWithTheWindow() async {
        let client = SimulatedClient(.loginExpired), settings = freshSettings()
        let model = AppModel(client: client, settings: settings)
        let controller = SettingsWindow(settings: settings, content: SettingsView(
            model: model, loginItem: LoginItem(service: SimulatedLoginItem()),
            shortcut: ShortcutRecorder(store: settings.store) { _ in NSObject() },
            notifier: Notifier(model: model, center: Center())
        )) {}
        defer { controller.window.close() }
        model.start()
        controller.show(.device)
        model.login.open(account: model.account)
        await eventually { controller.window.attachedSheet != nil }
        #expect(settings.pane == .device && model.login.email == "name@example.com")
        model.login.cancel()
        await eventually { controller.window.attachedSheet == nil }
    }

    @Test func fitsEachPane() async throws {
        let client = SimulatedClient(.filter)
        client.answerTime = .milliseconds(300)
        let settings = freshSettings()
        let model = AppModel(client: client, settings: settings)
        let center = Center(), service = SimulatedLoginItem(.enabled)
        let notifier = Notifier(model: model, center: center), loginItem = LoginItem(service: service)
        var isTaken = false
        let shortcut = ShortcutRecorder(store: settings.store) { _ in isTaken ? nil : NSObject() }
        var shows = 0
        let controller = SettingsWindow(settings: settings, content: SettingsView(
            model: model, loginItem: loginItem, shortcut: shortcut, notifier: notifier
        )) { shows += 1 }
        let window = controller.window
        defer { window.close() }
        model.start()
        controller.show(.general)
        await wait(500)
        #expect(window.title == "General" && window.toolbar?.selectedItemIdentifier?.rawValue == "general")
        #expect(window.styleMask.isDisjoint(with: [.miniaturizable, .resizable]))
        #expect(window.contentLayoutRect.width == 600)
        #expect(abs(window.contentLayoutRect.height - 728) < 8, "\(window.contentLayoutRect.height)")
        try save(window, "general")
        let top = window.frame.maxY

        settings.menuBarDisplay = .iconOnly
        settings.unit = .celsius
        shortcut.start()
        await wait(300)
        try save(window, "general-recording")
        shortcut.type(try #require(NSEvent.keyEvent(
            with: .keyDown, location: .zero, modifierFlags: [.control, .option], timestamp: 0, windowNumber: 0,
            context: nil, characters: "t", charactersIgnoringModifiers: "t", isARepeat: false, keyCode: 17
        )))
        #expect(!shortcut.isRecording && !shortcut.isBlocked)
        isTaken = true
        shortcut.start()
        shortcut.cancel()
        #expect(shortcut.isBlocked)
        center.current = .denied
        await notifier.refresh()
        service.status = .requiresApproval
        loginItem.refresh()
        await wait(300)
        try save(window, "general-blocked")
        service.refuses = true
        loginItem.isOn = false
        await wait(300)
        try save(window, "general-login-item-refused")

        settings.pane = .device
        await wait(500)
        #expect(window.title == "Device")
        #expect(abs(window.contentLayoutRect.height - 219) < 5, "\(window.contentLayoutRect.height)")
        #expect(abs(window.frame.maxY - top) < 1, "the title bar stays where it is")
        try save(window, "device")

        model.reconnect()
        await wait(450)
        try save(window, "device-reconnecting")
        await eventually { model.connection == .connected }
        for (name, connection) in [("ac-offline", Connection.acOffline), ("offline", .offline), ("stopped", .stopped)] {
            client.connect(connection)
            await wait(300)
            try save(window, "device-\(name)")
        }
        client.connect(.loggedOut)
        await wait(300)
        try save(window, "device-login-expired")
        client.connect(.connected)
        settings.rename(try #require(model.device), to: "Bedroom")
        client.refusal = .keychain
        model.logOut()
        await eventually { model.logOutProblem != nil }
        await wait(300)
        try save(window, "device-logout-refused")
        client.refusal = nil
        model.logOut()
        await eventually { model.connection == .loggedOut }
        await wait(300)
        try save(window, "device-logged-out")

        model.login.open(account: nil)
        await wait(600)
        let sheet = try #require(window.attachedSheet)
        try save(sheet, "login")
        model.login.email = "me@example.com"
        model.login.password = "wrong"
        model.login.next()
        await eventually { model.login.error != nil }
        await wait(300)
        try save(sheet, "login-refused")
        #expect(sheet.firstResponder is NSText, "the keyboard is back in a field")
        model.login.password = "right"
        model.login.next()
        await eventually { model.login.step == .code }
        await wait(300)
        try save(sheet, "code")
        model.login.code = "000000"
        model.login.next()
        await eventually { model.login.error != nil && !model.login.isWorking }
        await wait(300)
        try save(sheet, "code-wrong")
        #expect(sheet.firstResponder is NSText)
        model.login.cancel()
        await eventually { window.attachedSheet == nil }
        #expect(settings.pane == .device)
    }
}}
