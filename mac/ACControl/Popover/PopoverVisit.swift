import Observation

/// Whether the popover is open, and how it was opened.
@Observable
final class PopoverVisit {
    var isOpen = false
    /// Opened with the keyboard, so the keyboard should work at once.
    var isByShortcut = false
}

/// Decides which connection changes VoiceOver says: only losing the AC and getting it back.
struct ConnectionNews {
    private var isAway = false

    mutating func text(for connection: Connection) -> String? {
        switch connection {
        case .connecting: return nil
        case .connected:
            defer { isAway = false }
            return isAway ? connection.text : nil
        case .offline, .noAppliance, .loggedOut:
            isAway = true
            return connection.text
        }
    }
}
