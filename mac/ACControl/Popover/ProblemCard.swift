import SwiftUI

/// Says what is wrong, what to do about it, and offers a button that does it.
///
/// It lies over the bottom of the AC's picture. So the controls stay where they are when it appears,
/// and nobody presses the wrong one.
struct ProblemCard: View {
    /// What to show.
    let problem: Problem
    /// Whether the button does something now.
    let isEnabled: Bool
    /// Lets the button take the keyboard.
    var focus: FocusState<PopoverView.Field?>.Binding
    /// Does what the button says.
    let onAction: (Problem.Action) -> Void
    /// Closes the card.
    let onClose: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: problem.symbol)
                .font(Theme.Fonts.problemIcon)
                .foregroundStyle(Theme.Colors.busy)
                .frame(width: 20)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(problem.title).font(Theme.Fonts.problemTitle).foregroundStyle(Theme.Colors.textPrimary)
                    Text(problem.advice).font(Theme.Fonts.status).foregroundStyle(Theme.Colors.textSecondary)
                }
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityElement(children: .combine)
                Button(problem.action.title) { onAction(problem.action) }
                    .buttonStyle(SettingsButtonStyle())
                    .keyboardControl { onAction(problem.action) }
                    .focused(focus, equals: .solution)
                    .accessibilityHint(problem.title)
                    .disabled(!isEnabled)
                    .padding(.top, 6)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if problem.canBeClosed {
                Button(action: onClose) { Image(.close) }
                    .buttonStyle(SettingsButtonStyle(isSquare: true))
                    .keyboardControl(action: onClose)
                    .accessibilityLabel("Close message")
            }
        }
        .padding(12)
        .surface(Theme.Colors.tooltip, border: Theme.Colors.borderStrong, radius: Theme.Radius.tile)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Problem")
    }
}
