import SwiftUI

/// The choice of fan speed, with a white pill that glides under the selected one.
struct FanSpeedControl: View {
    /// The speeds to show, from left to right.
    let speeds: [FanSpeed]

    /// The speed the AC uses, or nil if it isn't known.
    ///
    /// Then there is no pill.
    let selected: FanSpeed?

    /// Called with the speed the user picks.
    let action: (FanSpeed) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ChoiceRow(items: speeds, spacing: Theme.Space.segments, action: action) { speed in
            Button { action(speed) } label: {
                Text(speed.rawValue)
                    .font(Theme.Fonts.tile)
                    .trimmedToCapitals(fontSize: Theme.Fonts.labelSize)
                    .foregroundStyle(speed == selected ? Theme.Colors.onAccent : Theme.Colors.textSecondary)
                    .animation(Theme.Motion.fanLabel, value: selected)
                    .frame(maxWidth: .infinity)
                    .frame(height: Theme.Size.segmentHeight)
                    .contentShape(.rect)
                    .contentShape(.focusEffect, .rect(cornerRadius: Theme.Radius.medium))
            }
            .buttonStyle(PlainStyle())
            .accessibilityLabel(speed == .med ? "Medium" : speed.rawValue)
            .accessibilityAddTraits(speed == selected ? .isSelected : [])
        }
        .background(alignment: .leading) { pill }
        .padding(3)
        .surface(Theme.Colors.raised, border: Theme.Colors.borderSubtle, radius: Theme.Radius.large)
    }

    /// The white shape behind the selected speed.
    ///
    /// All segments are equally wide, so its place follows from the number of the segment.
    @ViewBuilder private var pill: some View {
        if let index = selected.flatMap(speeds.firstIndex) {
            GeometryReader { track in
                let gaps = Theme.Space.segments * CGFloat(speeds.count - 1)
                let width = (track.size.width - gaps) / CGFloat(speeds.count)
                RoundedRectangle(cornerRadius: Theme.Radius.medium, style: .circular)
                    .fill(Theme.Colors.accent)
                    .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                    .frame(width: width)
                    .offset(x: CGFloat(index) * (width + Theme.Space.segments))
                    .animation(reduceMotion ? nil : Theme.Motion.fanPill, value: selected)
            }
        }
    }
}
