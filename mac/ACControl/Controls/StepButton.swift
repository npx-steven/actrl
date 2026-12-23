import SwiftUI

/// The round − or + button.
///
/// It steps as soon as it is pressed, then repeats faster and faster while held. SwiftUI's own
/// button acts only when it is let go, so this one follows the mouse itself.
struct StepButton: View {
    /// The − or + sign.
    let icon: ImageResource
    /// What VoiceOver calls it.
    let label: String

    /// Why the button does nothing now, or nil if it works.
    ///
    /// It can still be pressed.
    let reason: String?

    /// The corner that the help tag lines up with.
    let tagAlignment: Alignment

    /// Takes one step.
    ///
    /// False ends the repeats.
    let step: () -> Bool

    /// Called with true when the button goes down, and with false when it comes up.
    let onHold: (Bool) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var isEnabled
    /// Whether the pointer is on it.
    @State private var isHovered = false
    /// Whether the mouse button is down on it.
    @State private var isPressed = false
    /// Whether the pointer has rested on it long enough to show the help tag.
    @State private var showsTag = false
    /// The steps while the button is held.
    @State private var repeats: Task<Void, Never>?

    /// Whether it looks as if it does nothing.
    private var isDimmed: Bool { reason != nil }

    var body: some View {
        let looksPressed = isPressed && !isDimmed
        Image(icon)
            .foregroundStyle(Theme.Colors.textPrimary)
            .opacity(isDimmed ? Theme.Opacity.disabledGlyph : 1)
            .animation(Theme.Motion.stepperGlyph, value: isDimmed)
            .frame(width: Theme.Size.round, height: Theme.Size.round)
            .background { Circle().fill(fill).animation(Theme.Motion.stepperFill, value: fill) }
            .overlay {
                Circle().strokeBorder(isDimmed ? Theme.Colors.borderDisabled : Theme.Colors.borderMedium)
            }
            .scaleEffect(looksPressed && !reduceMotion ? 0.94 : 1)
            .animation(Theme.Motion.stepperPress, value: looksPressed)
            .contentShape(.circle)
            .contentShape(.focusEffect, .circle)
            .gesture(press)
            .onHover { isHovered = $0 && isEnabled }
            .onDisappear { release() }
            .keyboardControl { _ = step() }
            .overlay(alignment: tagAlignment) { tag }
            // Show the reason after the pointer has rested here for a moment.
            .task(id: isHovered && isDimmed) {
                showsTag = false
                guard isHovered, isDimmed else { return }
                try? await Task.sleep(for: Theme.Motion.helpTagDelay)
                if !Task.isCancelled { showsTag = true }
            }
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityHint(reason ?? "")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { _ = step() }
    }

    /// The color of the circle.
    private var fill: Color {
        if isDimmed { return Theme.Colors.disabledFill }
        if isPressed { return Theme.Colors.stepperPressed }
        return isHovered ? Theme.Colors.stepperHover : Theme.Colors.raisedStrong
    }

    /// The help tag above the button.
    private var tag: some View {
        HelpTag(text: reason ?? "")
            .fixedSize()
            .offset(x: tagAlignment == .topLeading ? 1 : -1, y: showsTag || reduceMotion ? 0 : 3)
            .alignmentGuide(.top) { $0[.bottom] + 7 }
            .opacity(showsTag && isDimmed ? 1 : 0)
            .animation(Theme.Motion.helpTag, value: showsTag)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    /// Follows the mouse from the press until it is let go or leaves the circle.
    private var press: some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                let center = Theme.Size.round / 2
                let isInside = hypot(drag.location.x - center, drag.location.y - center) <= center
                if !isPressed, drag.translation == .zero {
                    isPressed = true
                    startRepeating()
                } else if !isInside {
                    release()
                }
            }
            .onEnded { _ in release() }
    }

    /// Steps now, and again and again until the button comes up or a step does nothing.
    private func startRepeating() {
        onHold(true)
        repeats = Task {
            var n = 0
            while !Task.isCancelled, step() {
                try? await Task.sleep(for: n == 0 ? Theme.Motion.holdDelay : Theme.Motion.holdInterval(n))
                n += 1
            }
        }
    }

    /// Ends the press.
    ///
    /// Does nothing if there is none.
    private func release() {
        guard isPressed else { return }
        isPressed = false
        repeats?.cancel()
        repeats = nil
        onHold(false)
    }
}

/// The small dark label that says why a button is dimmed.
struct HelpTag: View {
    /// The reason.
    let text: String

    var body: some View {
        Text(text)
            .font(Theme.Fonts.helpTag)
            .foregroundStyle(Theme.Colors.textTooltip)
            .padding(.horizontal, 9)
            .frame(height: 25)
            .surface(Theme.Colors.tooltip, border: Theme.Colors.borderMedium, radius: Theme.Radius.small)
            .shadow(color: .black.opacity(0.45), radius: 7, y: 4)
    }
}
