import SwiftUI

struct PopoverView: View {
    let model: AppModel
    let picture: ACModel
    var visit = PopoverVisit()
    var onSettings: () -> Void = {}

    @Environment(\.colorSchemeContrast) private var contrast
    @FocusState private var isPowerFocused: Bool
    @State private var news = ConnectionNews()

    var body: some View {
        VStack(spacing: Theme.Space.sections) {
            header
            ACPicture(picture: picture, unit: model.pictureState.unit, isOn: model.isOn)
            controls
                .compositingGroup()  // dims as one picture, so black text on white stays black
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
        .task(id: visit.isOpen) {  // after the button has learned that it takes focus
            isPowerFocused = visit.isOpen && visit.isByShortcut
        }
        .onChange(of: model.connection, initial: true) {
            if let text = news.text(for: model.connection), visit.isOpen {
                AccessibilityNotification.Announcement(text).post()
            }
        }
    }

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
                .focused($isPowerFocused)
                .disabled(!model.isReachable)
                .opacity(model.isReachable ? 1 : Theme.Opacity.off(contrast))
        }
    }

    private var controls: some View {
        VStack(spacing: Theme.Space.sections) {
            TemperatureCard(model: model).zIndex(1)  // its help tag covers its neighbors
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

private struct ControlSection<Content: View>: View {
    let title: String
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
    let picture: ACModel
    let unit: ACModelState.Unit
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
                ACModelView(model: picture)  // the web page fades itself
            }
        }
        .frame(width: Theme.Size.modelWidth, height: Theme.Size.modelHeight)
        .accessibilityHidden(true)
    }
}
