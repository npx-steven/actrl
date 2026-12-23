import AppKit
import Observation

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItem?
    private var panel: PopoverPanel?
    private var settingsWindow: SettingsWindow?
    private var shortcut: ShortcutRecorder?
    private var notifier: Notifier?
    private let visit = PopoverVisit()
    private var didCheckLogin = false

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        // Tests bring their own parts
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        NSApp.mainMenu = MainMenu.make(settings: #selector(openSettings), target: self)

        let parts = Self.makeParts()
        let settings = parts.settings
        let model = AppModel(client: parts.client, settings: settings)
        let picture = ACModel(), visit = visit
        let panel = PopoverPanel(content: PopoverView(
            model: model, picture: picture, visit: visit, onSettings: { [weak self] in self?.openSettings() }
        ))
        let statusItem = StatusItem { [weak self] in self?.togglePopover() }
        let shortcut = ShortcutRecorder(store: settings.store) { [weak self] in self?.togglePopover(byShortcut: true) }
        let notifier = Notifier(model: model, center: SystemNotifications())
        let loginItem = parts.loginItem
        panel.onOpenChange = { isOpen in
            picture.setOpen(isOpen)
            visit.isOpen = isOpen
            // After the click that opened it, which clears the highlight
            DispatchQueue.main.async { statusItem.button.highlight(isOpen) }
        }
        settingsWindow = SettingsWindow(
            settings: settings,
            content: SettingsView(model: model, loginItem: loginItem, shortcut: shortcut, notifier: notifier)
        ) {
            loginItem.refresh()
            Task { await notifier.refresh() }
        }
        keepUpdated { [weak self] in
            statusItem.show(model.menuBarTemperature, spoken: model.spokenMenuBarStatus)
            picture.show(model.pictureState)
            notifier.update()
            self?.askForLogin(model.connection)
        }

        self.model = model
        self.panel = panel
        self.statusItem = statusItem
        self.shortcut = shortcut
        self.notifier = notifier
        #if !DEBUG
        loginItem.turnOnAtFirstLaunch(settings.store)
        #endif
        model.start()
    }

    func applicationWillTerminate(_: Notification) { model?.stop() }

    /// Opening the app again, for example when its icon doesn't fit in the menu bar.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        openSettings()
        return false
    }

    /// With no login there is nothing to control, so start there. Only at launch.
    private func askForLogin(_ connection: Connection) {
        guard !didCheckLogin, connection != .connecting else { return }
        didCheckLogin = true
        if connection == .loggedOut { settingsWindow?.show(.device) }
    }

    @objc private func openSettings() {
        panel?.hide()
        settingsWindow?.show()
    }

    private func togglePopover(byShortcut: Bool = false) {
        guard let panel, let statusItem else { return }
        if !panel.isVisible { visit.isByShortcut = byShortcut }
        panel.toggle(under: statusItem.button)
    }

    private static func makeParts() -> (client: any DeviceClient, settings: AppSettings, loginItem: LoginItem) {
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["AC_SIMULATE"],
            let preset = SimulatedClient.Preset(rawValue: name),
            let store = UserDefaults(suiteName: "io.github.npx-steven.ac-control.simulated") {
            return (SimulatedClient(preset), AppSettings(store: store), LoginItem(service: SimulatedLoginItem(.enabled)))
        }
        #endif
        return (HelperClient(program: HelperClient.defaultProgram), AppSettings(), LoginItem())
    }
}

/// Runs the update now and again after every change to a value it reads.
func keepUpdated(_ update: @escaping @MainActor @Sendable () -> Void) {
    withObservationTracking(update) {
        DispatchQueue.main.async { keepUpdated(update) }
    }
}
