import AppKit
import Carbon.HIToolbox

/// A key with ⌃, ⌥ or ⌘.
struct Shortcut: Codable, Equatable {
    /// The key, by its place on the keyboard.
    var keyCode: UInt16
    /// The modifier keys, as `NSEvent` counts them.
    var modifiers: UInt
    /// The key as shown, such as "A" or "Space".
    var key: String

    /// The modifier keys as a set.
    private var flags: NSEvent.ModifierFlags { .init(rawValue: modifiers) }

    /// Makes a shortcut from a key press.
    ///
    /// Returns nil for one that can't be a shortcut, such as a letter alone.
    ///
    /// - Parameter event: The key press.
    init?(_ event: NSEvent) {
        let flags = event.modifierFlags.intersection([.control, .option, .shift, .command])
        guard !flags.isDisjoint(with: [.control, .option, .command]),
            // A key such as Space has no letter to show, so it has a name here. Others show what
            // they type.
            let key = Self.names[Int(event.keyCode)] ?? event.characters(byApplyingModifiers: [])?.uppercased(),
            !key.isEmpty
        else { return nil }
        keyCode = event.keyCode
        modifiers = flags.rawValue
        self.key = key
    }

    /// The modifier keys in the order macOS uses, with their names in other places.
    private static let symbols: [(flag: NSEvent.ModifierFlags, symbol: String, word: String, carbon: Int)] = [
        (.control, "⌃", "Control", controlKey), (.option, "⌥", "Option", optionKey),
        (.shift, "⇧", "Shift", shiftKey), (.command, "⌘", "Command", cmdKey),
    ]

    /// The modifier keys of this shortcut.
    private var pressed: [(flag: NSEvent.ModifierFlags, symbol: String, word: String, carbon: Int)] {
        Self.symbols.filter { flags.contains($0.flag) }
    }

    /// The shortcut as shown, such as "⌃⌥T".
    var text: String { pressed.map(\.symbol).joined() + key }
    /// The shortcut as VoiceOver says it, such as "Control Option T".
    var spoken: String { (pressed.map(\.word) + [Self.words[key] ?? key]).joined(separator: " ") }
    /// The modifier keys in the numbers that ``HotKey`` needs.
    var carbonModifiers: UInt32 { UInt32(pressed.reduce(0) { $0 | $1.carbon }) }

    /// Whether macOS itself uses this shortcut, for example for Spotlight.
    ///
    /// This asks macOS for its whole list each time.
    var isUsedByMacOS: Bool {
        var list: Unmanaged<CFArray>?
        guard CopySymbolicHotKeys(&list) == noErr,
            let used = list?.takeRetainedValue() as? [[String: Any]]
        else { return false }
        return used.contains {
            $0[kHISymbolicHotKeyEnabled] as? Bool == true
                && $0[kHISymbolicHotKeyCode] as? Int == Int(keyCode)
                && $0[kHISymbolicHotKeyModifiers] as? Int == Int(carbonModifiers)
        }
    }

    /// Names for VoiceOver, for keys that show a symbol.
    private static let words = ["←": "Left Arrow", "→": "Right Arrow", "↑": "Up Arrow", "↓": "Down Arrow",
                                "↩": "Return", "⇥": "Tab", "⌫": "Delete", "⌦": "Forward Delete"]

    /// Names for keys that type nothing one could show.
    private static let names: [Int: String] = [
        kVK_Space: "Space", kVK_Return: "↩", kVK_ANSI_KeypadEnter: "Enter", kVK_Tab: "⇥",
        kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Home: "Home", kVK_End: "End",
        kVK_PageUp: "Page Up", kVK_PageDown: "Page Down", kVK_Help: "Help",
        kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
        kVK_F1: "F1", kVK_F2: "F2", kVK_F3: "F3", kVK_F4: "F4", kVK_F5: "F5", kVK_F6: "F6", kVK_F7: "F7",
        kVK_F8: "F8", kVK_F9: "F9", kVK_F10: "F10", kVK_F11: "F11", kVK_F12: "F12", kVK_F13: "F13",
        kVK_F14: "F14", kVK_F15: "F15", kVK_F16: "F16", kVK_F17: "F17", kVK_F18: "F18", kVK_F19: "F19",
        kVK_F20: "F20",
    ]
}
