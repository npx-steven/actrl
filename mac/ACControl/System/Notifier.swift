import AppKit
import Observation
import UserNotifications

/// Whether macOS lets the app send notifications.
enum NotificationPermission {
    case notAsked, allowed, denied
}

/// What the app needs from Notification Center.
///
/// Tests use one that sends nothing.
protocol NotificationCenterService {
    /// Reads whether notifications are allowed.
    ///
    /// - Returns: The user's answer so far.
    func permission() async -> NotificationPermission

    /// Lets macOS ask the user, which it does only once.
    ///
    /// - Returns: The user's answer.
    func ask() async -> NotificationPermission

    /// Sends a notification now.
    ///
    /// - Parameters:
    ///   - title: The bold first line.
    ///   - body: The text under it.
    func post(title: String, body: String) async
}

/// Decides when to tell the user something about the AC.
///
/// There are three kinds: the connection is lost, the filter needs cleaning, and the room has
/// reached the set temperature. Each is told once, not again and again.
@Observable
final class Notifier {
    /// Whether macOS lets the app send notifications, as last read.
    private(set) var permission = NotificationPermission.notAsked

    /// What the app knows about the AC.
    @ObservationIgnored private let model: AppModel
    /// Sends the notifications.
    @ObservationIgnored private let center: any NotificationCenterService
    /// How long the AC must be out of reach before the user hears of it.
    @ObservationIgnored private let outageDelay: Duration
    /// Whether the AC was reachable and the user hasn't been told that it is gone.
    @ObservationIgnored private var wasConnected = false
    /// The wait before telling about a lost connection.
    @ObservationIgnored private var outage: Task<Void, Never>?
    /// What the room is moving toward, or nil while the AC isn't heating or cooling.
    @ObservationIgnored private var goal: Goal?
    /// Whether the room has reached the goal, so there is nothing more to tell.
    @ObservationIgnored private var hasReached = true

    /// The settings the room is moving toward.
    ///
    /// New ones start over.
    private struct Goal: Equatable {
        /// Heat or Cool, which says from which side the room comes.
        var mode: Mode
        /// The set temperature in °F.
        var target: Int
    }

    /// Creates the notifier.
    ///
    /// It does nothing until ``update()`` is called.
    ///
    /// - Parameters:
    ///   - model: What the app knows about the AC.
    ///   - center: Sends the notifications.
    ///   - outageDelay: How long the AC must be out of reach before the user hears of it.
    init(model: AppModel, center: any NotificationCenterService, outageDelay: Duration = .seconds(10)) {
        self.model = model
        self.center = center
        self.outageDelay = outageDelay
    }

    /// Whether the user has refused notifications, so the switches in Settings do nothing.
    var isBlocked: Bool { permission == .denied }

    /// Reads the permission again, which the user can change in System Settings.
    func refresh() async { permission = await center.permission() }

    /// Asks for permission if the user hasn't been asked yet.
    func askIfNeeded() async {
        await refresh()
        if permission == .notAsked { permission = await center.ask() }
    }

    /// Looks for something to tell.
    ///
    /// Call it after every change to the model.
    func update() {
        checkConnection(model.connection)
        checkFilter()
        checkRoom()
    }

    /// Tells about a lost connection, once for each time it is lost.
    ///
    /// A short interruption isn't worth telling, and neither is logging out.
    ///
    /// - Parameter connection: The state of the connection.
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
        case .offline, .acOffline, .stopped:
            guard wasConnected, outage == nil else { break }
            // Once per outage, and not for a short one
            outage = Task { [weak self, outageDelay] in
                try? await Task.sleep(for: outageDelay)
                guard !Task.isCancelled, let self else { return }
                wasConnected = false
                outage = nil
                if let problem = model.connectionProblem, model.settings.notifiesConnection {
                    await notify("Connection lost", "Your Mac can’t reach \(model.deviceName). \(problem.advice)")
                }
            }
        case .connecting, .noAppliance: break
        }
    }

    /// Tells that the filter needs cleaning, once until it is clean again.
    private func checkFilter() {
        guard model.isReachable, model.capabilities?.filterAlert == true, let isDue = model.state.filterDue
        else { return }
        // Saved, so a restart doesn't tell the user again.
        let store = model.settings.store, key = "didNotifyFilter"
        if !isDue {
            store.removeObject(forKey: key)
        } else if model.settings.notifiesFilter, !store.bool(forKey: key) {
            store.set(true, forKey: key)
            Task { await notify("Filter needs cleaning", "Clean the filter on \(model.deviceName).") }
        }
    }

    /// Tells that the room has reached the set temperature.
    ///
    /// Only the room can cause this. If the user moves the target to where the room already is,
    /// there is nothing to tell.
    private func checkRoom() {
        // Not while a change is on its way.
        guard model.status == .connected || model.status == .failed, let room = model.state.roomTemperature else { return }
        guard model.isOn, !model.isTargetLocked, let mode = model.state.mode, let target = model.state.target
        else {
            goal = nil
            return
        }
        // How many °F the room is beyond the target.
        let past = mode == .heat ? room - Double(target) : Double(target) - room
        if goal != Goal(mode: mode, target: target) {
            goal = Goal(mode: mode, target: target)
            // A new goal: the user moved the target, not the room.
            hasReached = past >= 0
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
            // Two degrees away again. A degree back and forth isn't news.
            hasReached = false
        }
    }

    /// Sends a notification if the user allows it, and asks first if needed.
    ///
    /// - Parameters:
    ///   - title: The bold first line.
    ///   - body: The text under it.
    private func notify(_ title: String, _ body: String) async {
        await askIfNeeded()
        if permission == .allowed { await center.post(title: title, body: body) }
    }

    /// Opens this app's page in System Settings, or System Settings itself if that fails.
    func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? ""
        let page = "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        if let url = URL(string: "\(page)?id=\(id)"), NSWorkspace.shared.open(url) { return }
        NSWorkspace.shared.open(URL(filePath: "/System/Applications/System Settings.app"))
    }
}

/// The real Notification Center.
final class SystemNotifications: NSObject, NotificationCenterService, UNUserNotificationCenterDelegate {
    /// This app's part of Notification Center.
    private var center: UNUserNotificationCenter { .current() }

    /// Prepares to show notifications also while the app is in front.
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

    /// Shows a notification also while the popover or Settings is in front.
    ///
    /// macOS would otherwise keep it quiet.
    nonisolated func userNotificationCenter(
        _: UNUserNotificationCenter, willPresent _: UNNotification
    ) async -> UNNotificationPresentationOptions { [.banner, .sound] }
}
