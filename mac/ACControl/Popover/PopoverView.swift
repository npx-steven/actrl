import SwiftUI

/// Everything in the popover: the room's temperature, the AC, its controls and the status.
///
/// It shows only the controls the AC has.
struct PopoverView: View {
    /// What to show, and what the controls change.
    let model: AppModel
    /// The 3D model of the AC.
    let picture: ACModel
    /// Whether the popover is open, and how it was opened.
    var visit = PopoverVisit()
    /// Opens Settings.
    var onSettings: () -> Void = {}
    /// Opens the login.
    var onLogIn: () -> Void = {}

    /// The buttons that can get the keyboard when the popover opens.
    enum Field { case power, solution }

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.openURL) private var openURL
    /// The button that has the keyboard, if it is one of these.
    @FocusState private var focus: Field?
    /// Decides what VoiceOver says about the connection.
    @State private var news = ConnectionNews()

    var body: some View {
        VStack(spacing: Theme.Space.sections) {
            header
            ACPicture(picture: picture, unit: model.pictureState.unit, isOn: model.isOn)
                .overlay(alignment: .bottom) { problem }
            controls
                // Dim everything as one picture, so black text on white stays black.
                .compositingGroup()
                .opacity(model.isOn ? 1 : Theme.Opacity.off(contrast))
                .disabled(!model.isReachable)
            StatusFooter(status: model.status, text: model.statusText, onSettings: onSettings)
        }
        .padding(Theme.Size.popoverInset)
        .frame(width: Theme.Size.popoverWidth)
        .background { PopoverSurface(isOn: model.isOn) }
        .environment(\.colorScheme, .dark)
        .environment(\.isKeyboardDriven, visit.isByShortcut)
        .fixedSize()
        // This runs after the button has learned that it can take the keyboard.
        .task(id: visit.isOpen) {
            guard visit.isOpen, visit.isByShortcut else { return focus = nil }
            // Without a connection, the power button does nothing.
            focus = model.isReachable ? .power : .solution
        }
        // The button that had the keyboard is gone once it has helped.
        .onChange(of: model.isReachable) {
            if model.isReachable, visit.isOpen, visit.isByShortcut { focus = .power }
        }
        .onChange(of: model.problem) {
            if let problem = model.problem, visit.isOpen {
                AccessibilityNotification.Announcement(problem.spoken).post()
            }
        }
        .onChange(of: model.connection, initial: true) {
            if let text = news.text(for: model.connection), visit.isOpen {
                AccessibilityNotification.Announcement(text).post()
            }
        }
    }

    /// The card about what is wrong, if anything is.
    private var problem: some View {
        ZStack {
            if let problem = model.problem {
                ProblemCard(
                    problem: problem, isEnabled: model.canSolveProblem, focus: $focus,
                    onAction: solve, onClose: model.closeFailure
                )
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : Theme.Motion.problem, value: model.problem)
    }

    /// Does what the button of a problem says.
    ///
    /// - Parameter action: What to do.
    private func solve(_ action: Problem.Action) {
        switch action {
        case .logIn: onLogIn()
        case .tryAgain: model.tryAgain()
        case .openNetworkSettings:
            if let url = URL(string: "x-apple.systempreferences:com.apple.Network-Settings.extension") { openURL(url) }
        }
    }

    /// The room's temperature and the power button.
    private var header: some View {
        HStack(spacing: 6) {
            Image(.thermometer).foregroundStyle(Theme.Colors.textSecondary)
            HStack(spacing: 8) {
                Text("Room").font(Theme.Fonts.room).foregroundStyle(Theme.Colors.textSecondary)
                Text(model.shownRoomTemperature.map { "\($0)\(model.settings.unit.symbol)" } ?? "—")
                    .font(Theme.Fonts.roomValue)
                    .foregroundStyle(Theme.Colors.textPrimary)
            }
            .accessibilityElement()
            .accessibilityAddTraits(.isHeader)
            .accessibilityLabel(
                model.shownRoomTemperature.map { "Room temperature \($0) \(model.settings.unit.spokenName)" }
                    ?? "Room temperature not available"
            )
            Spacer()
            PowerButton(isOn: model.isOn, action: model.togglePower)
                .focused($focus, equals: .power)
                .disabled(!model.isReachable)
                .opacity(model.isReachable ? 1 : Theme.Opacity.off(contrast))
        }
    }

    /// The temperature card, and a section for everything the AC can change.
    private var controls: some View {
        VStack(spacing: Theme.Space.sections) {
            // In front, because its help tag covers its neighbors.
            TemperatureCard(model: model).zIndex(1)
            if let capabilities = model.capabilities {
                ControlSection(title: "Mode") {
                    ChoiceRow(items: capabilities.modes, spacing: Theme.Space.grid, action: model.pick) { mode in
                        ModeTile(
                            mode: mode, isSelected: model.state.mode == mode, isPicked: model.pickedMode == mode
                        ) { model.pick(mode) }
                    }
                }
                if !capabilities.fanSpeeds.isEmpty {
                    ControlSection(title: "Fan") {
                        FanSpeedControl(
                            speeds: capabilities.fanSpeeds, selected: model.state.fan, action: model.pick
                        )
                    }
                }
                if !capabilities.features.isEmpty {
                    ControlSection(title: "Features") {
                        ChoiceRow(
                            items: capabilities.features, spacing: Theme.Space.grid, action: model.toggle
                        ) { feature in
                            FeatureChip(feature: feature, isOn: model.state.isOn(feature)) { model.toggle(feature) }
                        }
                    }
                }
            }
        }
    }
}

/// A small heading with a control under it.
private struct ControlSection<Content: View>: View {
    /// The heading.
    ///
    /// VoiceOver says it as the name of the group.
    let title: String

    /// The control.
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Theme.Space.label) {
            Text(title)
                .font(Theme.Fonts.section)
                .foregroundStyle(Theme.Colors.textTertiary)
                .frame(height: Theme.Size.sectionLabel)
                .accessibilityHidden(true)
            content
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// The 3D model, or a still picture of the same kind of AC if 3D doesn't work.
private struct ACPicture: View {
    /// The 3D model.
    let picture: ACModel
    /// The kind of AC, for the still picture.
    let unit: ACModelState.Unit
    /// Whether the AC is on, for the still picture.
    let isOn: Bool

    var body: some View {
        Group {
            if picture.isUnavailable {
                Image("\(unit.rawValue)-\(isOn ? "on" : "off")")
                    .mask(LinearGradient(stops: [
                        .init(color: .black, location: 0.58), .init(color: .black.opacity(0.55), location: 0.78),
                        .init(color: .clear, location: 1),
                    ], startPoint: .top, endPoint: .bottom))
            } else {
                // No mask here, because the web page fades itself.
                ACModelView(model: picture)
            }
        }
        .frame(width: Theme.Size.modelWidth, height: Theme.Size.modelHeight)
        .accessibilityHidden(true)
    }
}
