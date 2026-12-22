import AppKit
import Observation
import UserNotifications

enum NotificationPermission {
    case notAsked, allowed, denied
}

protocol NotificationCenterService {
    func permission() async -> NotificationPermission
    func ask() async -> NotificationPermission
    func post(title: String, body: String) async
}

/// Decides when to tell the user something about the AC.
@Observable
final class Notifier {
    private(set) var permission = NotificationPermission.notAsked

    @ObservationIgnored private let model: AppModel
    @ObservationIgnored private let center: any NotificationCenterService
    @ObservationIgnored private let outageDelay: Duration
    @ObservationIgnored private var wasConnected = false
    @ObservationIgnored private var outage: Task<Void, Never>?
    @ObservationIgnored private var goal: Goal?
    @ObservationIgnored private var hasReached = true

    /// The settings the room is moving toward. A new goal starts over.
    private struct Goal: Equatable {
        var mode: Mode
        var target: Int
    }

    init(model: AppModel, center: any NotificationCenterService, outageDelay: Duration = .seconds(10)) {
        self.model = model
        self.center = center
        self.outageDelay = outageDelay
    }

    /// Whether the switches do anything.
    var isBlocked: Bool { permission == .denied }

    func refresh() async { permission = await center.permission() }

    /// The user turned a switch on.
    func askIfNeeded() async {
        await refresh()
        if permission == .notAsked { permission = await center.ask() }
    }

    /// Call after every change to the model.
    func update() {
        checkConnection(model.connection)
        checkFilter()
        checkRoom()
    }

    private func checkConnection(_ connection: Connection) {
        switch connection {
        case .connected:
            wasConnected = true
            outage?.cancel()
            outage = nil
        case .loggedOut:
            wasConnected = false
            outage?.cancel()
            outage = nil
        case .offline where wasConnected && outage == nil:
            // Once per outage, and not for a short one
            outage = Task { [weak self, outageDelay] in
                try? await Task.sleep(for: outageDelay)
                guard !Task.isCancelled, let self else { return }
                wasConnected = false
                outage = nil
                if model.connection == .offline, model.settings.notifiesConnection {
                    await notify("Connection lost", "Your Mac can’t reach \(model.deviceName).")
                }
            }
        case .connecting, .offline, .noAppliance: break
        }
    }

    private func checkFilter() {
        guard model.isReachable, model.capabilities?.filterAlert == true, let isDue = model.state.filterDue
        else { return }
        // Remembered, so a restart doesn't tell the user again
        let store = model.settings.store, key = "didNotifyFilter"
        if !isDue {
            store.removeObject(forKey: key)
        } else if model.settings.notifiesFilter, !store.bool(forKey: key) {
            store.set(true, forKey: key)
            Task { await notify("Filter needs cleaning", "Clean the filter on \(model.deviceName).") }
        }
    }

    private func checkRoom() {
        // Not while a change is on its way
        guard model.status == .connected, let room = model.state.roomTemperature else { return }
        guard model.isOn, !model.isTargetLocked, let mode = model.state.mode, let target = model.state.target
        else {
            goal = nil
            return
        }
        let past = mode == .heat ? room - Double(target) : Double(target) - room  // °F beyond the target
        if goal != Goal(mode: mode, target: target) {
            goal = Goal(mode: mode, target: target)
            hasReached = past >= 0  // the user moved the target, not the room
        } else if past >= 0, !hasReached {
            hasReached = true
            guard model.settings.notifiesTarget else { return }
            let unit = model.settings.unit
            Task {
                await notify(
                    "Room reached \(unit.shown(Double(target)))\(unit.symbol)",
                    "\(model.deviceName) has reached your set temperature."
                )
            }
        } else if past <= -2 {
            hasReached = false  // a degree back and forth isn't news
        }
    }

    private func notify(_ title: String, _ body: String) async {
        await askIfNeeded()
        if permission == .allowed { await center.post(title: title, body: body) }
    }

    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        if let url = URL(string: "\(page)?id=\(id)"), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(filePath: "/System/Applications/System Settings.app"))
    }
}

/// The real Notification Center.
final class SystemNotifications: NSObject, NotificationCenterService, UNUserNotificationCenterDelegate {
    private var center: UNUserNotificationCenter { .current() }

    override init() {
        super.init()
        center.delegate = self
    }

    func permission() async -> NotificationPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        default: .allowed
        }
    }

    func ask() async -> NotificationPermission {
        _ = try? await center.requestAuthorization(options: [.alert, .sound])
        return await permission()
    }

    func post(title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Also while the popover or Settings is in front.
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}
