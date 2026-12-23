import Observation

/// Whether the popover is open, and how it was opened.
@Observable
final class PopoverVisit {
    /// Whether the popover is open.
    var isOpen = false
    /// Whether it was opened with the shortcut, so the keyboard should work at once.
    var isByShortcut = false
}

/// Decides which connection changes VoiceOver says.
///
/// Only losing the AC and getting it back are worth interrupting for.
struct ConnectionNews {
    /// Whether the AC was lost and hasn't come back.
    private var isAway = false

    /// Takes note of a change in the connection.
    ///
    /// - Parameter connection: The new state.
    /// - Returns: What to say, or nil for nothing.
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
