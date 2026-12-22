import SwiftUI

extension EnvironmentValues {
    /// The user opened the popover with the keyboard, so all controls take it, even when
    /// Keyboard navigation is off in System Settings. That is how macOS comes.
    @Entry var isKeyboardDriven = false
}

extension View {
    /// Makes a control reachable with Tab, and pressed with Space or Return.
    func keyboardControl(action: @escaping () -> Void) -> some View { modifier(KeyboardControl(action: action)) }
}

private struct KeyboardControl: ViewModifier {
    let action: () -> Void
    @Environment(\.isKeyboardDriven) private var isKeyboardDriven

    func body(content: Content) -> some View {
        content
            .focusable(false)  // a button's own focus would be a second stop
            .focusable(interactions: isKeyboardDriven ? .automatic : .activate)
            .onKeyPress(keys: [.space, .return], phases: .down) { _ in
                action()
                return .handled
            }
    }
}

/// A row of choices. ← and → move the keyboard focus without choosing anything,
/// because choosing changes the AC.
struct ChoiceRow<Item: Hashable, Choice: View>: View {
    let items: [Item]
    let spacing: CGFloat
    let action: (Item) -> Void
    @ViewBuilder let choice: (Item) -> Choice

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
