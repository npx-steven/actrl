import AppKit

/// The icon and temperature in the menu bar.
final class StatusItem: NSObject {
    let button: NSStatusBarButton
    private let item: NSStatusItem
    private let onClick: () -> Void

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
        button.sendAction(on: .leftMouseDown)
        button.setAccessibilityLabel("AC Control")
    }

    func show(_ temperature: Int?, spoken: String) {
        button.imagePosition = temperature == nil ? .imageOnly : .imageLeading
        button.attributedTitle = NSAttributedString(
            string: temperature.map { " \($0)°" } ?? "",
            attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .medium)]
        )
        button.setAccessibilityValue(spoken)
    }

    @objc private func clicked() { onClick() }
}
