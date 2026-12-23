import AppKit
import SwiftUI

/// A standard Mac settings window: the toolbar picks the pane, and the window fits it.
final class SettingsWindow: NSObject, NSToolbarDelegate {
    let window: NSWindow
    private let settings: AppSettings
    private let onShow: () -> Void

    /// `onShow` runs whenever the window comes to the front.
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

    func show(_ pane: SettingsPane? = nil) {
        if let pane { settings.pane = pane }
        if !window.isVisible { window.center() }
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    @objc private func cameToFront() { onShow() }

    private func showPane() {
        window.title = settings.pane.title
        window.toolbar?.selectedItemIdentifier = settings.pane.item
    }

    @objc private func picked(_ item: NSToolbarItem) {
        if let pane = SettingsPane.allCases.first(where: { $0.item == item.itemIdentifier }) { settings.pane = pane }
    }

    /// macOS stretches toolbar images to 32 points, so this leaves space around a 20-point icon.
    private static func toolbarImage(_ icon: ImageResource) -> NSImage {
        let image = NSImage(size: NSSize(width: 32, height: 32), flipped: false) { area in
            NSImage(resource: icon).draw(in: area.insetBy(dx: 6, dy: 6))
            return true
        }
        image.isTemplate = true
        return image
    }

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
    var title: String { self == .general ? "General" : "Device" }
    var item: NSToolbarItem.Identifier { .init(rawValue) }
}
