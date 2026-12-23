import Observation
import OSLog
import ServiceManagement

/// What macOS says about opening the app at login.
///
/// Tests use one that leaves the Mac alone.
protocol LoginItemService {
    /// Whether the app opens at login, or waits for the user's approval.
    var status: SMAppService.Status { get }

    /// Opens the app at login from now on.
    ///
    /// - Throws: An error from macOS if it refuses.
    func register() throws

    /// Stops opening the app at login.
    ///
    /// - Throws: An error from macOS if it refuses.
    func unregister() throws
}

extension SMAppService: LoginItemService {}

/// The "Open at login" setting.
///
/// macOS keeps the real one, and the user can also change it in System Settings. So it is read
/// again whenever Settings shows.
@Observable
final class LoginItem {
    /// What macOS last said.
    private(set) var status: SMAppService.Status
    /// Whether macOS refused the last change.
    private(set) var didFail = false
    /// The part of macOS that keeps the setting.
    @ObservationIgnored private let service: any LoginItemService

    /// Reads the setting.
    ///
    /// - Parameter service: The part of macOS that keeps it.
    init(service: any LoginItemService = SMAppService.mainApp) {
        self.service = service
        status = service.status
    }

    /// Whether the switch is on.
    ///
    /// It is also on while macOS waits for the user's approval.
    var isOn: Bool {
        get { status == .enabled || status == .requiresApproval }
        set {
            didFail = false
            do {
                try newValue ? service.register() : service.unregister()
            } catch {
                Logger(subsystem: Bundle.main.bundleIdentifier ?? "ACtrl", category: "login item")
                    .error("\(error.localizedDescription)")
                didFail = true
            }
            status = service.status
        }
    }

    /// Whether the user still has to allow it in System Settings.
    var needsApproval: Bool { status == .requiresApproval }

    /// Reads the setting again.
    func refresh() {
        if status != service.status { didFail = false }  // The user changed it in System Settings.
        status = service.status
    }

    /// Turns the setting on the first time the app runs.
    ///
    /// A user who turns it off later is left alone.
    ///
    /// - Parameter store: Remembers that this was done.
    func turnOnAtFirstLaunch(_ store: UserDefaults) {
        guard !store.bool(forKey: "didSetLoginItem") else { return }
        store.set(true, forKey: "didSetLoginItem")
        if !isOn { isOn = true }
    }

    /// Opens System Settings where the user can allow it.
    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

#if DEBUG
/// Stands in for macOS and changes nothing on this Mac.
final class SimulatedLoginItem: LoginItemService {
    /// What it says about the setting.
    var status: SMAppService.Status
    /// What the status becomes after turning it on.
    var next = SMAppService.Status.enabled
    /// Whether it refuses every change.
    var refuses = false

    /// Creates a pretend setting.
    ///
    /// - Parameter status: What it says at first.
    init(_ status: SMAppService.Status = .notRegistered) { self.status = status }
    func register() throws { try change(to: next) }
    func unregister() throws { try change(to: .notRegistered) }

    /// Changes the setting, unless it refuses.
    ///
    /// - Parameter new: The new status.
    /// - Throws: An error like the one from macOS.
    private func change(to new: SMAppService.Status) throws {
        if refuses { throw CocoaError(.userCancelled) }
        status = new
    }
}
#endif
