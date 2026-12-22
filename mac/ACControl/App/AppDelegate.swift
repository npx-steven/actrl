import AppKit
import Observation

@main
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var model: AppModel?
    private var statusItem: StatusItem?
    private var panel: PopoverPanel?

    static func main() {
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_: Notification) {
        // Tests bring their own parts
        guard ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }

        let model = AppModel(client: Self.makeClient(), settings: AppSettings())
        let picture = ACModel()
        let panel = PopoverPanel(content: PopoverView(model: model, picture: picture))
        let statusItem = StatusItem { [weak self] in self?.togglePopover() }
        panel.onOpenChange = { isOpen in
            picture.setOpen(isOpen)
            // After the click that opened it, which clears the highlight
            DispatchQueue.main.async { statusItem.button.highlight(isOpen) }
        }
        keepUpdated {
            statusItem.show(model.menuBarTemperature, spoken: model.spokenMenuBarStatus)
            picture.show(model.pictureState)
        }

        self.model = model
        self.panel = panel
        self.statusItem = statusItem
        model.start()
    }

    func applicationWillTerminate(_: Notification) { model?.stop() }

    private func togglePopover() {
        guard let panel, let statusItem else { return }
        panel.toggle(under: statusItem.button)
    }

    private static func makeClient() -> any DeviceClient {
        #if DEBUG
        if let name = ProcessInfo.processInfo.environment["AC_SIMULATE"],
            let preset = SimulatedClient.Preset(rawValue: name) {
            return SimulatedClient(preset)
        }
        #endif
        return HelperClient(program: HelperClient.defaultProgram)
    }
}

/// Runs the update now and again after every change to a value it reads.
func keepUpdated(_ update: @escaping @MainActor @Sendable () -> Void) {
    withObservationTracking(update) {
        DispatchQueue.main.async { keepUpdated(update) }
    }
}
