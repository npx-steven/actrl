import SwiftUI

extension EnvironmentValues {
    /// Whether the user opened the popover with the keyboard, so all controls take it.
    ///
    /// They do so even when Keyboard navigation is off in System Settings, which is how macOS
    /// comes.
    @Entry var isKeyboardDriven = false
}

extension View {
    /// Makes a control reachable with Tab, and pressed with Space or Return.
    ///
    /// - Parameter action: What pressing it does.
    /// - Returns: The view, ready for the keyboard.
    func keyboardControl(action: @escaping () -> Void) -> some View { modifier(KeyboardControl(action: action)) }
}

/// Gives a view the keyboard behavior of a button.
private struct KeyboardControl: ViewModifier {
    /// What pressing it does.
    let action: () -> Void
    @Environment(\.isKeyboardDriven) private var isKeyboardDriven

    func body(content: Content) -> some View {
        content
            // A button's own focus would be a second stop for Tab.
            .focusable(false)
            .focusable(interactions: isKeyboardDriven ? .automatic : .activate)
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in
                action()
                return .handled
            }
    }
}

/// A row of choices for the keyboard as well as the mouse.
///
/// ← and → move the keyboard focus without choosing anything, because choosing changes the AC.
/// Space or Return chooses.
struct ChoiceRow<Item: Hashable, Choice: View>: View {
    /// The choices, from left to right.
    let items: [Item]
    /// The space between them.
    let spacing: CGFloat

    /// Called with the choice the user picks with the keyboard.
    ///
    /// The views handle clicks themselves.
    let action: (Item) -> Void

    /// Makes the view for one choice.
    @ViewBuilder let choice: (Item) -> Choice

    /// The choice that has the keyboard, or nil.
    @FocusState private var focused: Item?

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(items, id: \.self) { item in
                choice(item).keyboardControl { action(item) }.focused($focused, equals: item)
            }
        }
        .onKeyPress(keys: [.leftArrow, .rightArrow], phases: [.down, .repeat]) { press in
            guard let focused, let index = items.firstIndex(of: focused) else { return .ignored }
            let next = index + (press.key == .rightArrow ? 1 : -1)
            if items.indices.contains(next) { self.focused = items[next] }
            return .handled
        }
    }
}
