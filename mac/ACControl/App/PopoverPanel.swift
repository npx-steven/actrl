import AppKit
import SwiftUI

/// The window under the menu bar item.
///
/// It takes the keyboard without making the app active, so the app the user was working in stays in
/// front. It closes like a menu: on Esc, or on a click anywhere else.
final class PopoverPanel: NSPanel {
    /// The space between the menu bar and the panel.
    private static let menuBarGap: CGFloat = 6
    /// The least space between the panel and the sides of the screen.
    private static let screenMargin: CGFloat = 8

    /// Called with true right after the panel opens, and with false right after it closes.
    var onOpenChange: ((Bool) -> Void)?

    /// Watches for clicks in other apps while the panel is open.
    private var clicksElsewhere: Any?

    /// When the panel last closed.
    ///
    /// It starts in the past, so the first click opens the panel.
    private var closedAt = ContinuousClock.now - .seconds(1)

    /// Creates the panel without showing it.
    ///
    /// - Parameter content: The view inside. The panel is always as large as this view.
    init(content: some View) {
        super.init(
            contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered, defer: true
        )
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        contentViewController = host
        title = "AC Control"
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        level = .popUpMenu
        animationBehavior = .none
        // A panel normally hides while its app isn't active, and this app rarely is.
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    // A window without a title bar otherwise refuses the keyboard.
    override var canBecomeKey: Bool { true }

    /// Opens the panel, or closes it if it is open.
    ///
    /// - Parameter item: The menu bar button to open under.
    func toggle(under item: NSStatusBarButton) {
        if isVisible {
            hide()
        } else if ContinuousClock.now - closedAt > .milliseconds(200) {
            // A click on the item can first close the panel as a click elsewhere. Without the short
            // wait, the same click would open it again.
            show(under: item)
        }
    }

    /// Opens the panel, centered under the menu bar item but never past the side of the screen.
    ///
    /// - Parameter item: The menu bar button to open under.
    func show(under item: NSStatusBarButton) {
        guard let itemWindow = item.window, let screen = itemWindow.screen ?? NSScreen.main else { return }
        // The first time, the content hasn't been measured yet.
        contentView?.layoutSubtreeIfNeeded()
        let size = contentViewController?.preferredContentSize ?? frame.size
        let anchor = itemWindow.convertToScreen(item.convert(item.bounds, to: nil))
        let area = screen.visibleFrame.insetBy(dx: Self.screenMargin, dy: 0)
        let x = min(max(anchor.midX - size.width / 2, area.minX), area.maxX - size.width)
        let top = min(anchor.minY, area.maxY) - Self.menuBarGap
        setFrame(NSRect(x: x, y: top - size.height, width: size.width, height: size.height), display: true)

        makeKeyAndOrderFront(nil)
        clicksElsewhere = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]
        ) { [weak self] _ in self?.hide() }
        onOpenChange?(true)
    }

    /// Closes the panel.
    ///
    /// It keeps its content, so opening it again is quick.
    func hide() {
        guard isVisible else { return }
        if let clicksElsewhere { NSEvent.removeMonitor(clicksElsewhere) }
        clicksElsewhere = nil
        orderOut(nil)
        closedAt = .now
        onOpenChange?(false)
    }

    // macOS calls this when the user presses Esc.
    override func cancelOperation(_ sender: Any?) { hide() }

    override func resignKey() {
        super.resignKey()
        // A menu or a window of ours took over; the gear menu keeps the panel key
        hide()
    }

    /// Changes the size, keeping the top edge under the menu bar.
    ///
    /// macOS would keep the bottom edge in place instead.
    override func setContentSize(_ size: NSSize) {
        let top = frame.maxY
        super.setContentSize(size)
        if isVisible { setFrameTopLeftPoint(NSPoint(x: frame.minX, y: top)) }
    }
}
