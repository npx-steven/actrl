import SwiftUI

struct ModeTile: View {
    let mode: Mode
    let isSelected: Bool
    /// The user just picked it: play its icon's animation once.
    let isPicked: Bool
    let action: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var plays = 0

    var body: some View {
        Button(action: action) {
            VStack(spacing: Theme.Space.tileContent) {
                Image(isSelected ? mode.selectedIcon : mode.icon)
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

    /// White that grows from the middle of the tile.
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

/// At size 1 the circle reaches past the corners.
private struct GrowingCircle: Shape {
    var size: CGFloat

    nonisolated var animatableData: CGFloat {
        get { size }
        set { size = newValue }
    }

    nonisolated func path(in rect: CGRect) -> Path {
        let radius = 0.75 * hypot(rect.width, rect.height) / 2.0.squareRoot() * size
        return Path(ellipseIn: CGRect(x: rect.midX - radius, y: rect.midY - radius, width: 2 * radius, height: 2 * radius))
    }
}

/// The small movement each icon makes when its mode is picked.
private struct IconGesture: ViewModifier {
    let mode: Mode
    let trigger: Int

    private struct Pose {
        var angle = 0.0, x = 1.0, y = 1.0, drop = 0.0
    }

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: Pose(), trigger: trigger) { icon, pose in
            icon.scaleEffect(x: pose.x, y: pose.y).rotationEffect(.degrees(pose.angle)).offset(y: pose.drop)
        } keyframes: { _ in
            KeyframeTrack(\.angle) {
                switch mode {
                case .cool:
                    // Ends at 60°, where the snowflake looks the same, then hops back to 0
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
    var icon: ImageResource {
        switch self {
        case .cool: .modeCool
        case .heat: .modeHeat
        case .dry: .modeDry
        case .fan: .modeFan
        }
    }

    var selectedIcon: ImageResource {
        switch self {
        case .cool: .modeCoolSelected
        case .heat: .modeHeatSelected
        case .dry: .modeDrySelected
        case .fan: .modeFanSelected
        }
    }
}
