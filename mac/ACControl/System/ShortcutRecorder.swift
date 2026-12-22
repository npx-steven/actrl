import AppKit
import Carbon.HIToolbox
import Observation

/// The shortcut that opens the popover from any app, and recording a new one.
@Observable
final class ShortcutRecorder {
    private(set) var shortcut: Shortcut?
    private(set) var isRecording = false
    /// The last one typed is taken. The one before it still works.
    private(set) var isTaken = false

    @ObservationIgnored private let store: UserDefaults
    @ObservationIgnored private let register: (Shortcut) -> AnyObject?
    @ObservationIgnored private var registration: AnyObject?
    @ObservationIgnored private var keys: Any?
    @ObservationIgnored private var focus: (any NSObjectProtocol)?
    @ObservationIgnored private var takenTask: Task<Void, Never>?

    /// Registering gives back something that keeps the shortcut working, or nil if it is taken.
    init(store: UserDefaults, register: @escaping (Shortcut) -> AnyObject?) {
        self.store = store
        self.register = register
        shortcut = store.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        registration = shortcut.flatMap(register)
    }

    convenience init(store: UserDefaults, action: @escaping () -> Void) {
        self.init(store: store) { shortcut in
            shortcut.isUsedByMacOS ? nil : HotKey(
                keyCode: UInt32(shortcut.keyCode), carbonModifiers: shortcut.carbonModifiers, action: action
            )
        }
    }

    func start() {
        guard !isRecording else { return }
        isRecording = true
        isTaken = false
        registration = nil  // or typing the current one would open the popover
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                type(event)
                return nil
            }
            cancel()  // a click anywhere
            return event
        }
        focus = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.cancel() } }
    }

    /// A key pressed while recording. One that can't be a shortcut is ignored.
    func type(_ event: NSEvent) {
        guard isRecording else { return }
        let isPlain = event.modifierFlags.isDisjoint(with: [.control, .option, .command])
        if event.keyCode == kVK_Escape, isPlain { return cancel() }
        guard let new = Shortcut(event) else { return }
        if let registration = register(new) {
            stop()
            shortcut = new
            self.registration = registration
            save()
        } else {
            cancel()
            showTaken()
        }
    }

    func cancel() {
        guard isRecording else { return }
        stop()
        registration = shortcut.flatMap(register)
    }

    func clear() {
        cancel()
        shortcut = nil
        registration = nil
        save()
    }

    private func stop() {
        isRecording = false
        if let keys { NSEvent.removeMonitor(keys) }
        if let focus { NotificationCenter.default.removeObserver(focus) }
        keys = nil
        focus = nil
    }

    private func showTaken() {
        isTaken = true
        takenTask?.cancel()
        takenTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.isTaken = false }
        }
    }

    private func save() { store.set(shortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "shortcut") }
}
