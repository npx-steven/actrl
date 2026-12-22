import AppKit
import SwiftUI

struct StatusFooter: View {
    let status: AppModel.Status
    let text: String

    var body: some View {
        HStack {
            HStack(spacing: 8) {
                Circle().fill(dot).frame(width: 8, height: 8).accessibilityHidden(true)
                Text(text).font(Theme.Fonts.status).foregroundStyle(Theme.Colors.textSecondary)
            }
            Spacer()
            GearMenu()
                .padding(.vertical, -Theme.Size.gearOutset)
                .padding(.trailing, -Theme.Size.gearOutset)
        }
        .frame(height: 20)
        .padding(.top, Theme.Space.footerTop)
        .padding(.top, 1)
        .overlay(alignment: .top) { Theme.Colors.borderSubtle.frame(height: 1) }
    }

    private var dot: Color {
        switch status {
        case .connected: Theme.Colors.connected
        case .syncing, .connecting: Theme.Colors.busy
        case .failed, .offline, .loggedOut: Theme.Colors.offline
        }
    }
}

private struct GearMenu: View {
    var body: some View {
        Menu {
            Button("Settings…") {}
                .keyboardShortcut(",")
                .disabled(true)  // the Settings window is the next step of the plan
            Button("About AC Control") {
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

private struct GearButtonStyle: ButtonStyle {
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        let isActive = isHovered || configuration.isPressed
        configuration.label
            .foregroundStyle(isActive ? Theme.Colors.accent : Theme.Colors.textSecondary)
            .frame(width: Theme.Size.gearButton, height: Theme.Size.gearButton)
            .background(isActive ? Theme.Colors.ghostHover : .clear, in: .rect(cornerRadius: Theme.Radius.medium))
            .contentShape(.rect)
            .onHover { isHovered = $0 }
    }
}
