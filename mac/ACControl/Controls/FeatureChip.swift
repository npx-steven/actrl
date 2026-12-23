import SwiftUI

/// A button that turns a feature, such as Sleep, on or off.
///
/// It is white while on.
struct FeatureChip: View {
    /// The feature it stands for.
    let feature: Feature
    /// Whether the feature is on.
    let isOn: Bool
    /// What a click does.
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(feature.icon)
                Text(feature.name)
                    .font(Theme.Fonts.small)
                    .trimmedToCapitals(fontSize: Theme.Fonts.smallSize)
            }
            .foregroundStyle(isOn ? Theme.Colors.onAccent : Theme.Colors.textSecondary)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.Size.chipHeight)
            .surface(
                isOn ? Theme.Colors.accent : Theme.Colors.raised,
                border: isOn ? Theme.Colors.accent : Theme.Colors.borderSubtle, radius: Theme.Radius.large
            )
            .animation(Theme.Motion.chip, value: isOn)
            .contentShape([.interaction, .focusEffect], .rect(cornerRadius: Theme.Radius.large))
        }
        .buttonStyle(PressableStyle())
        .help(feature.hint)
        .accessibilityAddTraits(.isToggle)
        .accessibilityValue(isOn ? "on" : "off")
    }
}

extension Feature {
    /// The feature's name in the app.
    var name: String { self == .sleep ? "Sleep" : "Swing" }
    /// The feature's icon.
    var icon: ImageResource { self == .sleep ? .featureSleep : .featureSwing }
    /// What the feature does, for the help tag.
    var hint: String {
        self == .sleep ? "Raises the temperature slowly overnight" : "Sweeps the louver up and down"
    }
}
