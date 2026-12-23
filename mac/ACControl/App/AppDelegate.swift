import AppKit
import Observation

/// Starts AC Control and connects its parts.
///
/// AC Control lives in the menu bar and has no icon in the Dock. This is the place to start
/// reading: ``applicationDidFinishLaunching(_:)`` creates every part and shows how they work
/// together.
///
/// ### Where things are
///
/// - `App`: the menu bar item, the panel under it and the app's hidden menu.
/// - `Device`: the AC, as the app sees it. ``HelperClient`` runs the Python helper from
///   `src/ge_ac`, and `Messages.swift` holds what the two say to each other.
/// - `Model`: what the app knows and does, without any views. Start with ``AppModel``.
/// - `Popover`: the window with the AC's controls. Start with ``PopoverView``.
/// - `Controls`: the buttons, tiles and switches that the screens are made of.
/// - `Settings`: the Settings window. Start with ``SettingsView``.
/// - `System`: what the app asks of macOS, such as notifications and opening at login.
/// - `Theme`: the design's colors, sizes and timings. See ``Theme``.
///
/// ### How a change reaches the AC
///
/// 1. A control calls the model, for example ``AppModel/togglePower()``.
/// 2. The model shows the change at once and sends a ``Command`` to its ``DeviceClient``.
/// 3. The helper passes it to GE's service, SmartHQ, and answers.
/// 4. The AC's new state comes back as a ``DeviceEvent``. The model stores it, and SwiftUI
///    updates the views that show it.
///
/// The project runs all code on the main thread unless the code says otherwise, for example with
/// `nonisolated`.
@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// What the app knows about the AC.
    private var model: AppModel?
    /// The icon in the menu bar.
    private var statusItem: StatusItem?
    /// The window with the controls, which opens under the icon.
    private var panel: PopoverPanel?
    /// The Settings window.
    private var settingsWindow: SettingsWindow?
    /// The shortcut that opens the popover from any app.
    private var shortcut: ShortcutRecorder?
    /// Tells the model whether this Mac has a network.
    private var networkWatch: NetworkWatch?
    /// Tells the user about the AC through Notification Center.
    private var notifier: Notifier?
    /// Whether the popover is open, and how it was opened.
    private let visit = PopoverVisit()

    /// Whether the app has already looked if someone is logged in.
    ///
    /// See ``askForLogin(_:)``.
    private var didCheckLogin = false

    /// Runs the app until it quits.
    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        // NSApplication doesn't keep its delegate alive, so this does.
        withExtendedLifetime(delegate) { app.run() }
    }

    /// Creates every part of the app, connects them and starts the helper.
    func applicationDidFinishLaunching(_: Notification) {
        // Tests run inside the app and bring their own parts.
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
        NSApp.mainMenu = MainMenu.make(settings: #selector(openSettings), target: self)

        let parts = Self.makeParts()
        let settings = parts.settings
        let model = AppModel(client: parts.client, settings: settings)
        let picture = ACModel(), visit = visit
        let panel = PopoverPanel(content: PopoverView(
            model: model, picture: picture, visit: visit,
            onSettings: { [weak self] in self?.openSettings() }, onLogIn: { [weak self] in self?.openLogin() }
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
            shortcut.refresh()
            Task { await notifier.refresh() }
        }
        // These parts aren't SwiftUI views, so nothing updates them by itself.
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
        // A Debug build must not add itself to the Mac's login items.
        #if !DEBUG
        loginItem.turnOnAtFirstLaunch(settings.store)
        #endif
        networkWatch = NetworkWatch { [weak model] in model?.networkChanged(isOnline: $0) }
        model.start()
    }

    /// Ends the helper together with the app.
    func applicationWillTerminate(_: Notification) { model?.stop() }

    /// Shows Settings when the user opens the app again.
    ///
    /// That is the way in when the icon doesn't fit in the menu bar.
    ///
    /// - Returns: False, because the app has already done what there is to do.
    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        openSettings()
        return false
    }

    /// Opens Settings at launch if nobody is logged in, because then there is nothing to control.
    ///
    /// It decides once, as soon as the helper has said more than "connecting". Logging out later
    /// doesn't open Settings.
    ///
    /// - Parameter connection: The newest state of the connection.
    private func askForLogin(_ connection: Connection) {
        guard !didCheckLogin, connection != .connecting else { return }
        didCheckLogin = true
        if connection == .loggedOut { settingsWindow?.show(.device) }
    }

    /// Closes the popover and shows Settings.
    @objc private func openSettings() {
        panel?.hide()
        settingsWindow?.show()
    }

    /// Closes the popover and opens the login in Settings.
    private func openLogin() {
        panel?.hide()
        settingsWindow?.show(.device)
        if let model { model.login.open(account: model.account) }
    }

    /// Opens the popover, or closes it if it is open.
    ///
    /// - Parameter byShortcut: Whether the user pressed the shortcut. The popover then takes the
    ///   keyboard at once.
    private func togglePopover(byShortcut: Bool = false) {
        guard let panel, let statusItem else { return }
        if !panel.isVisible { visit.isByShortcut = byShortcut }
        panel.toggle(under: statusItem.button)
    }

    /// Makes the parts that differ between the real app and one with a simulated AC.
    ///
    /// In a Debug build, the environment variable `AC_SIMULATE` picks a simulated AC, for example
    /// `AC_SIMULATE=full`. Its names are the cases of `SimulatedClient.Preset`. That app has
    /// settings of its own and leaves the Mac's login items alone.
    ///
    /// - Returns: The way to the AC, the app's settings and the "Open at login" setting.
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

/// Runs an update now and again after every change to a value it reads.
///
/// SwiftUI does this for its views. This is for the AppKit parts, such as the menu bar item. It
/// never stops, so the update should hold on to windows and the like weakly if they can go away.
///
/// - Parameter update: Reads values from `@Observable` objects and shows them.
func keepUpdated(_ update: @escaping @MainActor @Sendable () -> Void) {
    withObservationTracking(update) {
        // Swift calls this just before the value changes, so read it a moment later.
        DispatchQueue.main.async { keepUpdated(update) }
    }
}
