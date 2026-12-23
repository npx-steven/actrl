import Carbon.HIToolbox

/// A keyboard shortcut that works in every app, using the function built into macOS.
final class HotKey {
    private static var actions: [UInt32: () -> Void] = [:]
    private static var nextID: UInt32 = 1
    private static var handler: EventHandlerRef?

    private let id: UInt32
    private let hotKey: EventHotKeyRef

    /// Nil if macOS refuses the shortcut, for example because it is taken.
    init?(keyCode: UInt32, carbonModifiers: UInt32, action: @escaping () -> Void) {
        Self.installHandler()
        let id = Self.nextID
        Self.nextID += 1
        var hotKey: EventHotKeyRef?
        let status = RegisterEventHotKey(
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
            MainActor.assumeIsolated { HotKey.actions[number]?() }
            return noErr
        }, 1, &pressed, nil, &handler)
    }
}
