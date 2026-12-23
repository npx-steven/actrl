import SwiftUI

/// The button for one mode.
///
/// It fills with white when selected.
struct ModeTile: View {
    /// The mode it stands for.
    let mode: Mode
    /// Whether the AC is in this mode.
    let isSelected: Bool
    /// Whether the user just picked it, which plays its icon's animation once.
    let isPicked: Bool
    /// What a click does.
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// How often the animation has played.
    ///
    /// Each new count plays it again.
    @State private var plays = 0

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.tileContent) {
                Image(isSelected ? mode.selectedIcon : mode.icon)
                    // The two icons differ slightly, so switch between them at once instead of
                    // fading.
                    .transaction { $0.animation = nil }
                    .modifier(IconGesture(mode: mode, trigger: plays))
                Text(mode.rawValue)
                    .font(Theme.Fonts.tile)
                    .trimmedToCapitals(fontSize: Theme.Fonts.labelSize)
            }
            .foregroundStyle(isSelected ? Theme.Colors.onAccent : Theme.Colors.textSecondary)
            .animation(Theme.Motion.tileColor, value: isSelected)
            .frame(maxWidth: .infinity)
            .frame(height: Theme.Size.tileHeight)
            .background { fill }
            .background(Theme.Colors.raised)
            .clipShape(.rect(cornerRadius: Theme.Radius.tile, style: .circular))
            .overlay {
                RoundedRectangle(cornerRadius: Theme.Radius.tile, style: .circular)
                    .strokeBorder(isSelected ? Theme.Colors.accent : Theme.Colors.borderSubtle)
                    .animation(Theme.Motion.tileColor, value: isSelected)
            }
            .contentShape([.interaction, .focusEffect], .rect(cornerRadius: Theme.Radius.tile))
        }
        .buttonStyle(PressableStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .onChange(of: isPicked) { if isPicked, !reduceMotion { plays += 1 } }
    }

    /// White that grows from the middle of the tile, or only fades in with Reduce Motion.
    @ViewBuilder private var fill: some View {
        if reduceMotion {
            Theme.Colors.accent
                .opacity(isSelected ? 1 : 0)
                .animation(Theme.Motion.tileFillReduced, value: isSelected)
        } else {
            Theme.Colors.accent
                .clipShape(GrowingCircle(size: isSelected ? 1 : 0))
                .animation(isSelected ? Theme.Motion.tileFillIn : Theme.Motion.tileFillOut, value: isSelected)
                .opacity(isSelected ? 1 : 0)
                .animation(isSelected ? Theme.Motion.tileFadeIn : Theme.Motion.tileFillOut, value: isSelected)
        }
    }
}

/// A circle that grows from the middle until it covers a tile.
private struct GrowingCircle: Shape {
    /// How far it has grown.
    ///
    /// At 1 it reaches past the corners.
    var size: CGFloat

    // SwiftUI changes this step by step to animate the shape.
    nonisolated var animatableData: CGFloat {
        get { size }
        set { size = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        // The same as `circle(75%)` in CSS, where the design comes from.
        let radius = 0.75 * hypot(rect.width, rect.height) / 2.0.squareRoot() * size
        return Path(ellipseIn: CGRect(x: rect.midX - radius, y: rect.midY - radius, width: 2 * radius, height: 2 * radius))
    }
}

/// The small movement each icon makes when its mode is picked.
private struct IconGesture: ViewModifier {
    /// The mode, which decides the movement.
    let mode: Mode
    /// The movement plays whenever this changes.
    let trigger: Int

    /// Where the icon is at one moment of the movement.
    private struct Pose {
        /// The turn in degrees, the size each way (1 is normal) and how far down it has moved.
        var angle = 0.0, x = 1.0, y = 1.0, drop = 0.0
    }

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Pose(), trigger: trigger) { icon, pose in
            icon.scaleEffect(x: pose.x, y: pose.y).rotationEffect(.degrees(pose.angle)).offset(y: pose.drop)
        } keyframes: { _ in
            KeyframeTrack(\.angle) {
                switch mode {
                case .cool:
                    // Ends at 60°, where the snowflake looks the same, then hops back to 0.
                    LinearKeyframe(68, duration: 0.35, timingCurve: Theme.Motion.standardCurve)
                    LinearKeyframe(60, duration: 0.15, timingCurve: Theme.Motion.standardCurve)
                    MoveKeyframe(0)
                case .fan:
                    LinearKeyframe(360, duration: 0.7, timingCurve: Theme.Motion.fanSpinCurve)
                    MoveKeyframe(0)
                case .heat, .dry:
                    MoveKeyframe(0)
                }
            }
            KeyframeTrack(\.x) {
                let steps = scales.x
                LinearKeyframe(steps.0, duration: scales.times.0, timingCurve: Theme.Motion.easeOutCurve)
                LinearKeyframe(steps.1, duration: scales.times.1, timingCurve: Theme.Motion.easeOutCurve)
                LinearKeyframe(1, duration: scales.times.2, timingCurve: Theme.Motion.easeOutCurve)
            }
            KeyframeTrack(\.y) {
                let steps = scales.y
                LinearKeyframe(steps.0, duration: scales.times.0, timingCurve: Theme.Motion.easeOutCurve)
                LinearKeyframe(steps.1, duration: scales.times.1, timingCurve: Theme.Motion.easeOutCurve)
                LinearKeyframe(1, duration: scales.times.2, timingCurve: Theme.Motion.easeOutCurve)
            }
            KeyframeTrack(\.drop) {
                let isDry = mode == .dry
                LinearKeyframe(isDry ? 3 : 0, duration: 0.15, timingCurve: Theme.Motion.easeOutCurve)
                LinearKeyframe(isDry ? -1.5 : 0, duration: 0.15, timingCurve: Theme.Motion.easeOutCurve)
                LinearKeyframe(0, duration: 0.2, timingCurve: Theme.Motion.easeOutCurve)
            }
        }
    }

    /// The two sizes each icon passes through on its way back to normal, and the time for each
    /// part.
    ///
    /// Heat pulses, Dry squashes like a drop, and the others keep their size.
    private var scales: (x: (Double, Double), y: (Double, Double), times: (Double, Double, Double)) {
        switch mode {
        case .heat: ((1.22, 1), (1.22, 1), (0.175, 0.325, 0.001))
        case .dry: ((0.92, 1.04), (1.1, 0.96), (0.15, 0.15, 0.2))
        case .cool, .fan: ((1, 1), (1, 1), (0.15, 0.15, 0.2))
        }
    }
}

extension Mode {
    /// The mode's icon.
    var icon: ImageResource {
        switch self {
        case .cool: .modeCool
        case .heat: .modeHeat
        case .dry: .modeDry
        case .fan: .modeFan
        }
    }

    /// The mode's icon on a white tile.
    var selectedIcon: ImageResource {
        switch self {
        case .cool: .modeCoolSelected
        case .heat: .modeHeatSelected
        case .dry: .modeDrySelected
        case .fan: .modeFanSelected
        }
    }
}
