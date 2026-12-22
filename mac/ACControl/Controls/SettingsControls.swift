import SwiftUI

/// The white switch in Settings.
struct SwitchStyle: ToggleStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        }
        .buttonStyle(PlainStyle())
        .accessibilityRepresentation { Toggle(isOn: configuration.$isOn) { configuration.label } }
    }
}

/// The small push button in Settings.
struct SettingsButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovered = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(Theme.Fonts.button)
            .foregroundStyle(Theme.Colors.textPrimary)
            .padding(.horizontal, 12)
            .frame(height: 26)
            .surface(
                isHovered && isEnabled ? Theme.Colors.buttonHover : Theme.Colors.raisedStrong,
                border: Theme.Colors.borderStrong, radius: Theme.Radius.button
            )
            .opacity(isEnabled ? 1 : 0.5)
            .onHover { isHovered = $0 }
    }
}

/// The compact choice in Settings: the selected segment is simply white.
struct SegmentedChoice<Choice: Hashable>: View {
    let name: String
    let choices: [Choice]
    @Binding var selection: Choice
    let title: (Choice) -> String
    var spokenTitle: ((Choice) -> String)?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: Theme.Space.segments) {
            ForEach(choices, id: \.self) { choice in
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
                        .animation(reduceMotion ? nil : Theme.Motion.segment, value: isSelected)
                }
                .buttonStyle(PlainStyle())
                .accessibilityLabel(spokenTitle?(choice) ?? title(choice))
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .padding(3)
        .surface(Theme.Colors.raised, border: Theme.Colors.borderSubtle, radius: Theme.Radius.medium)
        .fixedSize()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(name)
    }
}
