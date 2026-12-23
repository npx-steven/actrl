import SwiftUI

/// The white switch in Settings.
struct SwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        Button { configuration.isOn.toggle() } label: {
            Capsule()
                .fill(configuration.isOn ? Theme.Colors.accent : Theme.Colors.switchOff)
                .animation(reduceMotion ? nil : Theme.Motion.switchTrack, value: configuration.isOn)
                .frame(width: 34, height: 20)
                .overlay(alignment: .leading) {
                    Circle()
                        .fill(configuration.isOn ? Theme.Colors.onAccent : Theme.Colors.accent)
                        .animation(reduceMotion ? nil : Theme.Motion.switchTrack, value: configuration.isOn)
                        .shadow(color: .black.opacity(0.35), radius: 1.5, y: 1)
                        .frame(width: 16, height: 16)
                        .offset(x: configuration.isOn ? 16 : 2)
                        .animation(reduceMotion ? nil : Theme.Motion.switchKnob, value: configuration.isOn)
                }
                .contentShape(.rect.inset(by: -4))
                .contentShape(.focusEffect, .capsule)
        }
        .buttonStyle(PlainStyle())
        .opacity(isEnabled ? 1 : 0.5)
        // For VoiceOver this is an ordinary switch.
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The small push button in Settings.
struct SettingsButtonStyle: ButtonStyle {
    /// Whether it is recording a shortcut, which adds a white border with a ring.
    var isActive = false
    /// Whether it holds just an icon.
    var isSquare = false

    func makeBody(configuration: Configuration) -> some View {
        SettingsButton(label: configuration.label, isActive: isActive, isSquare: isSquare)
    }
}

/// The look of the push button.
///
/// It is a view of its own because a style can't remember the pointer.
private struct SettingsButton<Label: View>: View {
    /// What is on the button.
    let label: Label
    /// Whether to show the white border with the ring.
    let isActive: Bool
    /// Whether it holds just an icon.
    let isSquare: Bool

    @Environment(\.isEnabled) private var isEnabled
    /// Whether the pointer is on it.
    @State private var isHovered = false

    var body: some View {
        label
            .font(Theme.Fonts.button)
            .foregroundStyle(Theme.Colors.textPrimary)
            .padding(.horizontal, isSquare ? 0 : 12)
            .frame(width: isSquare ? 26 : nil, height: 26)
            .surface(
                isHovered && isEnabled ? Theme.Colors.buttonHover : Theme.Colors.raisedStrong,
                border: isActive ? Theme.Colors.accent : Theme.Colors.borderStrong, radius: Theme.Radius.button
            )
            .background {
                if isActive {
                    RoundedRectangle(cornerRadius: Theme.Radius.button + 3, style: .circular)
                        .fill(Theme.Colors.focusRing).padding(-3)
                }
            }
            .contentShape(.focusEffect, .rect(cornerRadius: Theme.Radius.button))
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { isHovered = $0 }
    }
}

/// The compact choice in Settings.
///
/// The selected segment is simply white.
struct SegmentedChoice<Choice: Hashable>: View {
    /// What the choice is about, for VoiceOver.
    let name: String
    /// The choices, from left to right.
    let choices: [Choice]
    /// The selected one.
    @Binding var selection: Choice
    /// Makes the text for a choice.
    let title: (Choice) -> String
    /// Makes the words VoiceOver says for a choice, if they differ from the text.
    var spokenTitle: ((Choice) -> String)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ChoiceRow(items: choices, spacing: Theme.Space.segments, action: { selection = $0 }) { choice in
            let isSelected = choice == selection
            Button { selection = choice } label: {
                Text(title(choice))
                    .font(Theme.Fonts.small)
                    .trimmedToCapitals(fontSize: Theme.Fonts.smallSize)
                    .foregroundStyle(isSelected ? Theme.Colors.onAccent : Theme.Colors.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(height: 24)
                    .background(isSelected ? Theme.Colors.accent : .clear, in: .rect(cornerRadius: Theme.Radius.small))
                    .contentShape(.rect)
                    .contentShape(.focusEffect, .rect(cornerRadius: Theme.Radius.small))
                    .animation(reduceMotion ? nil : Theme.Motion.segment, value: isSelected)
            }
            .buttonStyle(PlainStyle())
            .accessibilityLabel(spokenTitle?(choice) ?? title(choice))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        }
        .padding(3)
        .surface(Theme.Colors.raised, border: Theme.Colors.borderSubtle, radius: Theme.Radius.medium)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}
