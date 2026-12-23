import SwiftUI

struct TemperatureCard: View {
    let model: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var bumps = 0

    var body: some View {
        let unit = model.settings.unit
        HStack {
            StepButton(
                icon: .minus, label: "Lower temperature", reason: reason(toLower: true),
                tagAlignment: .topLeading, step: { step(-1) }, onHold: model.holdTarget
            )
            Spacer()
            RollingNumber(value: model.shownTarget, unit: unit)
                .foregroundStyle(Theme.Colors.textPrimary)
                .overlay(alignment: .topTrailing) {
                    Text(unit.symbol)
                        .font(Theme.Fonts.unit)
                        .foregroundStyle(Theme.Colors.textTertiary)
                        .trimmedToCapitals(fontSize: Theme.Fonts.unitSize)
                        .fixedSize()
                        .opacity(model.shownTarget == nil ? 0 : 1)
                        .alignmentGuide(.trailing) { $0[.leading] }
                }
                .opacity(model.isTargetLocked || model.shownTarget == nil ? Theme.Opacity.locked(contrast) : 1)
                .animation(Theme.Motion.lock, value: model.isTargetLocked)
                .modifier(Bump(trigger: bumps))
                .accessibilityElement()
                .accessibilityLabel("Temperature")
                .accessibilityValue(spokenTarget)
                .accessibilityAdjustableAction { direction in
                    switch direction {
                    case .increment: _ = step(1)
                    case .decrement: _ = step(-1)
                    @unknown default: break
                    }
                }
            Spacer()
            StepButton(
                icon: .plus, label: "Raise temperature", reason: reason(toLower: false),
                tagAlignment: .topTrailing, step: { step(1) }, onHold: model.holdTarget
            )
        }
        .onKeyPress(keys: [.upArrow, .rightArrow, .downArrow, .leftArrow], phases: [.down, .repeat]) { press in
            _ = step(press.key == .upArrow || press.key == .rightArrow ? 1 : -1)
            return .handled
        }
        .padding(.horizontal, 15)
        .frame(height: Theme.Size.temperatureCard)
        .surface(Theme.Colors.raised, border: Theme.Colors.borderSubtle, radius: Theme.Radius.card)
    }

    private func step(_ step: Int) -> Bool {
        switch model.stepTarget(by: step) {
        case .changed: return true
        case .atLimit:
            if !reduceMotion { bumps += 1 }
            return false
        case .ignored: return false
        }
    }

    private func reason(toLower: Bool) -> String? {
        if model.isTargetLocked, let mode = model.state.mode { return "Not used in \(mode.rawValue) mode" }
        guard let shown = model.shownTarget else { return nil }
        let limits = model.limits, symbol = model.settings.unit.symbol
        if toLower, shown <= limits.lowerBound { return "Lowest setting is \(limits.lowerBound)\(symbol)" }
        if !toLower, shown >= limits.upperBound { return "Highest setting is \(limits.upperBound)\(symbol)" }
        return nil
    }

    private var spokenTarget: String {
        if model.isTargetLocked, let mode = model.state.mode {
            return "Temperature is not used in \(mode.rawValue) mode"
        }
        return model.shownTarget.map { "\($0) \(model.settings.unit.spokenName)" } ?? "Not available"
    }
}

/// A short sideways shake when the temperature can't go further.
private struct Bump: ViewModifier {
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { number, time in
            number.offset(x: Self.offset(at: Theme.Motion.easeOutCurve.value(at: time)))
        } keyframes: { _ in
            MoveKeyframe(0)
            LinearKeyframe(1, duration: 0.32)
        }
    }

    /// Straight lines between five evenly spaced points.
    nonisolated static func offset(at progress: Double) -> Double {
        let points = [0.0, -6, 5, -3, 1, 0]
        let position = min(max(progress, 0), 1) * 5
        let index = min(Int(position), 4)
        return points[index] + (points[index + 1] - points[index]) * (position - Double(index))
    }
}
