import SwiftUI

/// What is inside the Settings window: the part that the toolbar picked.
struct SettingsView: View {
    /// What the app knows about the AC.
    ///
    /// It also has the app's own choices.
    let model: AppModel

    /// The "Open at login" setting.
    let loginItem: LoginItem
    /// The shortcut that opens the popover.
    let shortcut: ShortcutRecorder
    /// Whether macOS lets the app send notifications.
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
        // A new identity for each part, so that it appears anew and fades in.
        .id(model.settings.pane)
        .padding(EdgeInsets(top: 18, leading: 23, bottom: 23, trailing: 23))
        .frame(width: 600)
        .fixedSize()
        .background { SettingsSurface() }
        .overlay(alignment: .top) { Theme.Colors.borderSubtle.frame(height: 1) }
        .environment(\.colorScheme, .dark)
    }
}

/// Fades a view in when it appears.
private struct FadeIn: ViewModifier {
    /// Whether to fade.
    ///
    /// If not, the view is simply there.
    let isOn: Bool

    /// Whether the view has appeared.
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .opacity(isShown || !isOn ? 1 : 0)
            .onAppear { withAnimation(isOn ? Theme.Motion.pane : nil) { isShown = true } }
    }
}

/// The window's background: black with a fainter glow than the popover's.
///
/// The title bar above it is plain black.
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
