import SwiftUI

struct SettingsView: View {
    let model: AppModel
    let loginItem: LoginItem
    let shortcut: ShortcutRecorder
    let notifier: Notifier

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            switch model.settings.pane {
            case .general:
                GeneralPane(
                    settings: model.settings, model: model, loginItem: loginItem,
                    shortcut: shortcut, notifier: notifier
                )
            case .device: DevicePane(model: model)
            }
        }
        .modifier(FadeIn(isOn: !reduceMotion))
        .id(model.settings.pane)
        .padding(EdgeInsets(top: 18, leading: 23, bottom: 23, trailing: 23))
        .frame(width: 600)
        .fixedSize()
        .background { SettingsSurface() }
        .overlay(alignment: .top) { Theme.Colors.borderSubtle.frame(height: 1) }
        .environment(\.colorScheme, .dark)
    }
}

private struct FadeIn: ViewModifier {
    let isOn: Bool
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .opacity(isShown || !isOn ? 1 : 0)
            .onAppear { withAnimation(isOn ? Theme.Motion.pane : nil) { isShown = true } }
    }
}

/// Black with a fainter glow than the popover's. The title bar above it is plain black.
private struct SettingsSurface: View {
    var body: some View {
        ZStack {
            Theme.Colors.surface
            BottomGlow(inner: 0.30, middle: 0.08, extraHeight: 100)
            Grain()
        }
        .compositingGroup()
        .clipped()
        .accessibilityHidden(true)
    }
}
