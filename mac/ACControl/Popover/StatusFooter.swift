import AppKit
import SwiftUI

/// The bottom of the popover, with the status and the gear menu.
struct StatusFooter: View {
    /// The status, which picks the color of the dot.
    let status: AppModel.Status
    /// The status in words.
    let text: String
    /// Opens Settings.
    let onSettings: () -> Void

    var body: some View {
        HStack {
            HStack(spacing: 8) {
                Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(text).font(Theme.Fonts.status).foregroundStyle(Theme.Colors.textSecondary)
            }
            Spacer()
            GearMenu(onSettings: onSettings)
                // The button is larger than its icon. Let it reach past the row, so the icon stays
                // in line.
                .padding(.vertical, -Theme.Size.gearOutset)
                .padding(.trailing, -Theme.Size.gearOutset)
        }
        .frame(height: 20)
        .padding(.top, Theme.Space.footerTop)
        .padding(.top, 1)
        .overlay(alignment: .top) { Theme.Colors.borderSubtle.frame(height: 1) }
    }

    /// The color of the dot.
    private var dot: Color {
        switch status {
        case .connected: Theme.Colors.connected
        case .syncing, .connecting: Theme.Colors.busy
        case .failed, .offline, .loggedOut: Theme.Colors.offline
        }
    }
}

/// The gear and its menu.
private struct GearMenu: View {
    /// Opens Settings.
    let onSettings: () -> Void

    var body: some View {
        Menu {
            Button("Settings…", action: onSettings)
                .keyboardShortcut(",")
            Button("About AC Control") {
                // The app isn't active while the popover is open, so the window could open behind
                // others.
                NSApp.activate()
                NSApp.orderFrontStandardAboutPanel()
            }
            Divider()
            Button("Quit AC Control") { NSApp.terminate(nil) }
                .keyboardShortcut("q")
        } label: {
            Image(.gear)
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(GearButtonStyle())
        .accessibilityLabel("Settings and more")
    }
}

/// Gives the gear the look from the design.
private struct GearButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        GearButton(label: configuration.label, isPressed: configuration.isPressed)
    }
}

/// The gear itself, which lights up under the pointer.
///
/// It is a view of its own because a style can't remember the pointer.
private struct GearButton<Label: View>: View {
    /// The gear icon.
    let label: Label
    /// Whether the mouse button is down on it.
    let isPressed: Bool

    /// Whether the pointer is on it.
    @State private var isHovered = false

    var body: some View {
        let isActive = isHovered || isPressed
        label
            .foregroundStyle(isActive ? Theme.Colors.accent : Theme.Colors.textSecondary)
            .frame(width: Theme.Size.gearButton, height: Theme.Size.gearButton)
            .background(isActive ? Theme.Colors.ghostHover : .clear, in: .rect(cornerRadius: Theme.Radius.medium))
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}
