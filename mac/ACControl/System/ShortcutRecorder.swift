import AppKit
import Carbon.HIToolbox
import Observation

/// The shortcut that opens the popover from any app, and recording a new one.
@Observable
final class ShortcutRecorder {
    /// The shortcut, or nil if the user hasn't chosen one.
    private(set) var shortcut: Shortcut?
    /// Whether the next key press becomes the shortcut.
    private(set) var isRecording = false

    /// Whether the last one typed was refused a moment ago.
    ///
    /// The one before it still works.
    private(set) var isTaken = false

    /// Where the shortcut is saved.
    @ObservationIgnored private let store: UserDefaults

    /// Makes a shortcut work.
    ///
    /// See ``init(store:register:)``.
    @ObservationIgnored private let register: (Shortcut) -> AnyObject?

    /// Keeps the shortcut working for as long as it is here.
    private var registration: AnyObject?

    /// Watches the keyboard and mouse while recording.
    @ObservationIgnored private var keys: Any?
    /// Watches for the window losing the keyboard while recording.
    @ObservationIgnored private var focus: (any NSObjectProtocol)?
    /// The wait before ``isTaken`` ends.
    @ObservationIgnored private var takenTask: Task<Void, Never>?

    /// Reads the saved shortcut and makes it work.
    ///
    /// If macOS refuses it now, ``isBlocked`` says so and ``refresh()`` can try again.
    ///
    /// - Parameters:
    ///   - store: Where the shortcut is saved.
    ///   - register: Makes a shortcut work. It gives back something that keeps it working, or nil
    ///     if the shortcut is taken.
    init(store: UserDefaults, register: @escaping (Shortcut) -> AnyObject?) {
        self.store = store
        self.register = register
        shortcut = store.data(forKey: "shortcut").flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
        registration = shortcut.flatMap(register)
    }

    /// Reads the saved shortcut and makes it work in every app.
    ///
    /// - Parameters:
    ///   - store: Where the shortcut is saved.
    ///   - action: What the shortcut does.
    convenience init(store: UserDefaults, action: @escaping () -> Void) {
        self.init(store: store) { shortcut in
            shortcut.isUsedByMacOS ? nil : HotKey(
                keyCode: UInt32(shortcut.keyCode), carbonModifiers: shortcut.carbonModifiers, action: action
            )
        }
    }

    /// Whether there is a shortcut that doesn't work, because another app or macOS uses it.
    var isBlocked: Bool { shortcut != nil && registration == nil && !isRecording }

    /// Tries a blocked shortcut again.
    ///
    /// The app that used it may have quit since.
    func refresh() {
        if isBlocked { registration = shortcut.flatMap(register) }
    }

    /// Begins to record a new shortcut.
    ///
    /// Esc, a click or another window stops it and keeps the old one.
    func start() {
        guard !isRecording else { return }
        isRecording = true
        isTaken = false
        // The old one must rest, or typing it would open the popover.
        registration = nil
        keys = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                type(event)
                return nil
            }
            // A click anywhere stops recording and still does what it normally does.
            cancel()
            return event
        }
        focus = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.cancel() } }
    }

    /// Takes a key press while recording.
    ///
    /// One that can't be a shortcut is ignored.
    ///
    /// - Parameter event: The key press.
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

    /// Stops recording and keeps the old shortcut.
    func cancel() {
        guard isRecording else { return }
        stop()
        registration = shortcut.flatMap(register)
    }

    /// Removes the shortcut.
    func clear() {
        cancel()
        shortcut = nil
        registration = nil
        save()
    }

    /// Stops watching the keyboard, the mouse and the window.
    private func stop() {
        isRecording = false
        if let keys { NSEvent.removeMonitor(keys) }
        if let focus { NotificationCenter.default.removeObserver(focus) }
        keys = nil
        focus = nil
    }

    /// Says for a moment that the shortcut is taken.
    private func showTaken() {
        isTaken = true
        takenTask?.cancel()
        takenTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { self?.isTaken = false }
        }
    }

    /// Saves the shortcut, or removes the saved one if there is none.
    private func save() { store.set(shortcut.flatMap { try? JSONEncoder().encode($0) }, forKey: "shortcut") }
}
