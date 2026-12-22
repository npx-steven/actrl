import AppKit
import SwiftUI

/// The window under the menu bar item. It takes the keyboard without making the
/// app active, and closes like a menu: on Esc or a click anywhere else.
final class PopoverPanel: NSPanel {
    private static let menuBarGap: CGFloat = 6
    private static let screenMargin: CGFloat = 8

    /// Called with true right after it opens and false right after it closes.
    var onOpenChange: ((Bool) -> Void)?

    private var clicksElsewhere: Any?
    private var closedAt = ContinuousClock.now - .seconds(1)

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
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
    }

    override var canBecomeKey: Bool { true }

    func toggle(under item: NSStatusBarButton) {
        if isVisible {
            hide()
        } else if ContinuousClock.now - closedAt > .milliseconds(200) {
            // A click on the item can first close the panel as a click elsewhere
            show(under: item)
        }
    }

    func show(under item: NSStatusBarButton) {
        guard let itemWindow = item.window, let screen = itemWindow.screen ?? NSScreen.main else { return }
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

    func hide() {
        guard isVisible else { return }
        if let clicksElsewhere { NSEvent.removeMonitor(clicksElsewhere) }
        clicksElsewhere = nil
        orderOut(nil)
        closedAt = .now
        onOpenChange?(false)
    }

    override func cancelOperation(_ sender: Any?) { hide() }

    override func resignKey() {
        super.resignKey()
        // A menu or a window of ours took over; the gear menu keeps the panel key
        hide()
    }

    /// Grow and shrink downward: the top edge stays under the menu bar.
    override func setContentSize(_ size: NSSize) {
        let top = frame.maxY
        super.setContentSize(size)
        if isVisible { setFrameTopLeftPoint(NSPoint(x: frame.minX, y: top)) }
    }
}
