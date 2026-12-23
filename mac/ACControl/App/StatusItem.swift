import AppKit

/// The icon and temperature in the menu bar.
final class StatusItem: NSObject {
    /// What the user sees and clicks.
    ///
    /// The popover opens under it.
    let button: NSStatusBarButton

    /// The item's place in the menu bar, which lasts as long as this object.
    private let item: NSStatusItem
    /// What a click does.
    private let onClick: () -> Void

    /// Adds the item to the menu bar.
    ///
    /// - Parameter onClick: Called when the user presses the mouse button on the item.
    init(onClick: @escaping () -> Void) {
        self.onClick = onClick
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        button = item.button!
        super.init()
        button.image = NSImage(resource: .menubarAc)
        button.imagePosition = .imageLeading
        button.imageHugsTitle = true
        button.target = self
        button.action = #selector(clicked)
        // React to the press itself, not to letting go, as menus do.
        button.sendAction(on: .leftMouseDown)
        button.setAccessibilityLabel("AC Control")
    }

    /// Shows a temperature next to the icon.
    ///
    /// - Parameters:
    ///   - temperature: The number to show, or nil for just the icon.
    ///   - spoken: What VoiceOver says for the item.
    func show(_ temperature: Int?, spoken: String) {
        button.imagePosition = temperature == nil ? .imageOnly : .imageLeading
        button.attributedTitle = NSAttributedString(
            string: temperature.map { " \($0)°" } ?? "",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)]
        )
        button.setAccessibilityValue(spoken)
    }

    /// Passes the click on.
    ///
    /// AppKit needs a method to call, not a closure.
    @objc private func clicked() { onClick() }
}
