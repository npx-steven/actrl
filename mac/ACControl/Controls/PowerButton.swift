import SwiftUI

/// The round button that turns the AC on or off.
///
/// It is white while the AC is on.
struct PowerButton: View {
    /// Whether the AC is on.
    let isOn: Bool
    /// What a click does.
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Image(.power)
                .foregroundStyle(isOn ? Theme.Colors.onAccent : Theme.Colors.textTertiary)
                .frame(width: Theme.Size.round, height: Theme.Size.round)
                .background(isOn ? Theme.Colors.accent : Theme.Colors.raised, in: .circle)
                .overlay { Circle().strokeBorder(Theme.Colors.borderMedium) }
                .contentShape([.interaction, .focusEffect], .circle)
        }
        .buttonStyle(PlainStyle())
        .keyboardControl(action: action)
        .accessibilityLabel(isOn ? "Turn AC off" : "Turn AC on")
    }
}
