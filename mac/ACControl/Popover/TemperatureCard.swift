import SwiftUI

/// The set temperature between its − and + buttons.
///
/// For VoiceOver the number is one control that can be adjusted. With the keyboard, the arrow keys
/// change it.
struct TemperatureCard: View {
    /// What to show and change.
    let model: AppModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    /// How often the number has been pushed against a limit.
    ///
    /// Each new count plays the shake once.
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
                // The unit hangs beside the number, so the number alone is centered.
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

    /// Changes the temperature by one step, and shakes the number if it can't go further.
    ///
    /// - Parameter step: +1 for warmer or -1 for cooler.
    /// - Returns: Whether the temperature moved, so whether holding the button should go on.
    private func step(_ step: Int) -> Bool {
        switch model.stepTarget(by: step) {
        case .changed: return true
        case .atLimit:
            if !reduceMotion { bumps += 1 }
            return false
        case .ignored: return false
        }
    }

    /// Says why a button does nothing now.
    ///
    /// - Parameter toLower: Whether it is the − button.
    /// - Returns: The reason to show, or nil if the button works.
    private func reason(toLower: Bool) -> String? {
        if model.isTargetLocked, let mode = model.state.mode { return "Not used in \(mode.rawValue) mode" }
        guard let shown = model.shownTarget else { return nil }
        let limits = model.limits, symbol = model.settings.unit.symbol
        if toLower, shown <= limits.lowerBound { return "Lowest setting is \(limits.lowerBound)\(symbol)" }
        if !toLower, shown >= limits.upperBound { return "Highest setting is \(limits.upperBound)\(symbol)" }
        return nil
    }

    /// The set temperature as VoiceOver says it.
    private var spokenTarget: String {
        if model.isTargetLocked, let mode = model.state.mode {
            return "Temperature is not used in \(mode.rawValue) mode"
        }
        return model.shownTarget.map { "\($0) \(model.settings.unit.spokenName)" } ?? "Not available"
    }
}

/// A short sideways shake when the temperature can't go further.
private struct Bump: ViewModifier {
    /// The shake plays whenever this changes.
    let trigger: Int

    func body(content: Content) -> some View {
        content.keyframeAnimator(initialValue: 0.0, trigger: trigger) { number, time in
            number.offset(x: Self.offset(at: Theme.Motion.easeOutCurve.value(at: time)))
        } keyframes: { _ in
            MoveKeyframe(0)
            LinearKeyframe(1, duration: 0.32)
        }
    }

    /// Works out how far to the side the number is, on straight lines between evenly spaced points.
    ///
    /// - Parameter progress: How much of the shake is over, from 0 to 1.
    /// - Returns: The distance in points. Negative is to the left.
    nonisolated static func offset(at progress: Double) -> Double {
        let points = [0.0, -6, 5, -3, 1, 0]
        let position = min(max(progress, 0), 1) * 5
        let index = min(Int(position), 4)
        return points[index] + (points[index + 1] - points[index]) * (position - Double(index))
    }
}
