import Observation
import OSLog
import ServiceManagement

/// What macOS says about opening the app at login.
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

/// Opening at login. macOS keeps the real setting, so it is read again whenever Settings shows.
@Observable
final class LoginItem {
    private(set) var status: SMAppService.Status
    @ObservationIgnored private let service: any LoginItemService

    init(service: any LoginItemService = SMAppService.mainApp) {
        self.service = service
        status = service.status
    }

    /// On also while macOS waits for the user's approval.
    var isOn: Bool {
        get { status == .enabled || status == .requiresApproval }
        set {
            do {
                try newValue ? service.register() : service.unregister()
            } catch {
                Logger(subsystem: "AC Control", category: "login item").error("\(error.localizedDescription)")
            }
            refresh()
        }
    }

    var needsApproval: Bool { status == .requiresApproval }

    func refresh() { status = service.status }

    /// It is on by default, but a user who turned it off is never asked again.
    func turnOnAtFirstLaunch(_ store: UserDefaults) {
        guard !store.bool(forKey: "didSetLoginItem") else { return }
        store.set(true, forKey: "didSetLoginItem")
        if !isOn { isOn = true }
    }

    func openSystemSettings() { SMAppService.openSystemSettingsLoginItems() }
}

#if DEBUG
/// Changes nothing on this Mac.
final class SimulatedLoginItem: LoginItemService {
    var status: SMAppService.Status
    var next = SMAppService.Status.enabled
    init(_ status: SMAppService.Status = .notRegistered) { self.status = status }
    func register() throws { status = next }
    func unregister() throws { status = .notRegistered }
}
#endif
