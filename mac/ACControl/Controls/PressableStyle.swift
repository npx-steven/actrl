import SwiftUI

/// A button that shrinks a little while pressed.
///
/// Mode tiles and feature chips use it.
struct PressableStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(Theme.Motion.press, value: configuration.isPressed)
    }
}

/// A button that doesn't change while pressed, for controls whose design has no such change.
struct PlainStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { configuration.label }
}
