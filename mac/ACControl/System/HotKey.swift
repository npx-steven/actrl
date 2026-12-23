import Carbon.HIToolbox

/// A keyboard shortcut that works in every app.
///
/// It uses `RegisterEventHotKey`, which is built into macOS and needs no permission from the user.
/// The shortcut works for as long as this object exists.
final class HotKey {
    /// What to do for each shortcut, by its number.
    ///
    /// The function macOS calls can't hold values of its own, so it looks here.
    private static var actions: [UInt32: () -> Void] = [:]

    /// The number for the next shortcut.
    private static var nextID: UInt32 = 1
    /// The one function that macOS calls for all shortcuts, once it is installed.
    private static var handler: EventHandlerRef?

    /// This shortcut's number.
    private let id: UInt32
    /// What macOS gave us to remove the shortcut again.
    private let hotKey: EventHotKeyRef

    /// Registers a shortcut.
    ///
    /// Returns nil if macOS refuses it. That happens if another app has registered the same
    /// shortcut only for itself, as this one does. It doesn't tell you about shortcuts that macOS
    /// itself uses. ``Shortcut/isUsedByMacOS`` does.
    ///
    /// - Parameters:
    ///   - keyCode: The key, by its place on the keyboard.
    ///   - carbonModifiers: The modifier keys, in the numbers this old part of macOS uses.
    ///   - action: What the shortcut does.
    init?(keyCode: UInt32, carbonModifiers: UInt32, action: @escaping () -> Void) {
        Self.installHandler()
        let id = Self.nextID
        Self.nextID += 1
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(
            // The signature spells "ACCT" and marks the shortcut as this app's.
            keyCode, carbonModifiers, EventHotKeyID(signature: 0x4143_4354, id: id),
            GetEventDispatcherTarget(), OptionBits(kEventHotKeyExclusive), &hotKey
        )
        guard status == noErr, let hotKey else { return nil }
        self.id = id
        self.hotKey = hotKey
        Self.actions[id] = action
    }

    isolated deinit {
        UnregisterEventHotKey(hotKey)
        Self.actions[id] = nil
    }

    /// Tells macOS once which function to call when a shortcut is pressed.
    private static func installHandler() {
        guard handler == nil else { return }
        var pressed = EventTypeSpec(
            eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed)
        )
        InstallEventHandler(GetEventDispatcherTarget(), { _, event, _ in
            var id = EventHotKeyID()
            GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            let number = id.id
            // macOS calls this on the main thread, which Swift can't know by itself.
            MainActor.assumeIsolated { HotKey.actions[number]?() }
            return noErr
        }, 1, &pressed, nil, &handler)
    }
}
