import AppKit
import SwiftUI

/// A standard Mac settings window.
///
/// The toolbar picks what to show, and the window fits it.
final class SettingsWindow: NSObject, NSToolbarDelegate {
    /// The window itself.
    let window: NSWindow
    /// The app's own choices, which include the open part.
    private let settings: AppSettings
    /// Runs whenever the window comes to the front.
    private let onShow: () -> Void

    /// Creates the window without showing it.
    ///
    /// - Parameters:
    ///   - settings: The app's own choices.
    ///   - content: What is inside. The window is always as large as this view.
    ///   - onShow: Runs whenever the window comes to the front.
    init(settings: AppSettings, content: some View, onShow: @escaping () -> Void) {
        self.settings = settings
        self.onShow = onShow
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        window = NSWindow(contentViewController: host)
        super.init()
        window.styleMask = [.titled, .closable]  // so minimize and zoom are dimmed
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = .black
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none  // the content draws the design's own line
        window.isReleasedWhenClosed = false
        window.collectionBehavior = .moveToActiveSpace
        let toolbar = NSToolbar(identifier: "Settings")
        toolbar.delegate = self
        toolbar.allowsUserCustomization = false
        toolbar.displayMode = .iconAndLabel
        window.toolbar = toolbar
        window.toolbarStyle = .preference
        NotificationCenter.default.addObserver(
            self, selector: #selector(cameToFront), name: NSWindow.didBecomeKeyNotification, object: window
        )
        keepUpdated { [weak self] in self?.showPane() }
    }

    /// Brings the window to the front.
    ///
    /// - Parameter pane: The part to show, or nil for the last one used.
    func show(_ pane: SettingsPane? = nil) {
        if let pane { settings.pane = pane }
        if !window.isVisible { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    /// Lets the app read again what the user may have changed in System Settings.
    @objc private func cameToFront() { onShow() }

    /// Makes the title and the toolbar match the open part.
    private func showPane() {
        window.title = settings.pane.title
        window.toolbar?.selectedItemIdentifier = settings.pane.item
    }

    /// Opens the part that the user clicked in the toolbar.
    ///
    /// - Parameter item: The clicked item.
    @objc private func picked(_ item: NSToolbarItem) {
        if let pane = SettingsPane.allCases.first(where: { $0.item == item.itemIdentifier }) { settings.pane = pane }
    }

    /// Makes an icon for the toolbar.
    ///
    /// macOS stretches toolbar images to 32 points, so this leaves space around a 20-point icon.
    ///
    /// - Parameter icon: The icon to use.
    /// - Returns: The icon in the middle of a larger image.
    private static func toolbarImage(_ icon: ImageResource) -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { area in
            NSImage(resource: icon).draw(in: area.insetBy(dx: 6, dy: 6))
            return true
        }
        image.isTemplate = true
        return image
    }

    // The toolbar asks these for its items: one for each part of Settings, and all can be selected.
    func toolbarAllowedItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] { SettingsPane.allCases.map(\.item) }
    func toolbarDefaultItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] { SettingsPane.allCases.map(\.item) }
    func toolbarSelectableItemIdentifiers(_: NSToolbar) -> [NSToolbarItem.Identifier] { SettingsPane.allCases.map(\.item) }

    func toolbar(
        _: NSToolbar, itemForItemIdentifier id: NSToolbarItem.Identifier, willBeInsertedIntoToolbar _: Bool
    ) -> NSToolbarItem? {
        guard let pane = SettingsPane.allCases.first(where: { $0.item == id }) else { return nil }
        let item = NSToolbarItem(itemIdentifier: id)
        item.label = pane.title
        item.image = Self.toolbarImage(pane == .general ? .tabGeneral : .tabDevice)
        item.target = self
        item.action = #selector(picked)
        return item
    }
}

private extension SettingsPane {
    /// The name of this part, for the toolbar and the window's title.
    var title: String { self == .general ? "General" : "Device" }
    /// How the toolbar names this part.
    var item: NSToolbarItem.Identifier { .init(rawValue) }
}
