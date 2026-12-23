import AppKit
import SwiftUI

struct GeneralPane: View {
    @Bindable var settings: AppSettings
    let model: AppModel
    @Bindable var loginItem: LoginItem
    let shortcut: ShortcutRecorder
    let notifier: Notifier

    var body: some View {
        VStack(spacing: Theme.Space.settings) {
            SettingsSection(title: "Startup") {
                SettingsRow(label: "Open at login", detail: "Starts AC Control when you log in to your Mac. On by default.") {
                    HStack(spacing: 10) {
                        if loginItem.needsApproval {
                            Button("Approve in System Settings…", action: loginItem.openSystemSettings)
                                .buttonStyle(SettingsButtonStyle())
                        }
                        Toggle("Open at login", isOn: $loginItem.isOn)
                            .toggleStyle(SwitchStyle())
                            .accessibilityHint("Starts AC Control when you log in to your Mac.")
                    }
                }
            }
            SettingsSection(title: "Menu bar") {
                SettingsRow(label: "Show next to the icon", detail: settings.menuBarDisplay.detail) {
                    SegmentedChoice(
                        name: "Show next to the icon", choices: MenuBarDisplay.allCases,
                        selection: $settings.menuBarDisplay, title: \.title
                    )
                }
            }
            SettingsSection(title: "Units") {
                SettingsRow(label: "Temperature", detail: "Starts out matching your Mac’s Language & Region.") {
                    SegmentedChoice(
                        name: "Temperature unit", choices: TemperatureUnit.allCases,
                        selection: $settings.unit, title: \.symbol, spokenTitle: \.spokenName
                    )
                }
            }
            SettingsSection(title: "Keyboard") {
                SettingsRow(label: "Open AC Control", detail: "Opens the controls from any app.") {
                    ShortcutField(shortcut: shortcut)
                }
            }
            SettingsSection(title: "Notifications") { notifications }
            footer
        }
    }

    @ViewBuilder private var notifications: some View {
        if model.capabilities?.filterAlert == true {
            alert("Filter needs cleaning", "When the unit says its filter is due.", $settings.notifiesFilter)
            RowDivider()
        }
        alert("Connection lost", "If your Mac can’t reach the AC.", $settings.notifiesConnection)
        RowDivider()
        if model.capabilities?.roomTemperature != false {
            alert("Room reaches target", "Once the room hits your set temperature.", $settings.notifiesTarget)
            RowDivider()
        }
        SettingsRow(label: "Banners and sounds", detail: "How alerts look and sound is set by macOS.") {
            Button(notifier.isBlocked ? "Allow in System Settings…" : "Open Notifications…") {
                notifier.openSystemSettings()
            }
            .buttonStyle(SettingsButtonStyle())
        }
    }

    private func alert(_ label: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        SettingsRow(label: label, detail: detail) {
            Toggle(label, isOn: isOn).toggleStyle(SwitchStyle()).accessibilityHint(detail)
        }
        .disabled(notifier.isBlocked)
        .onChange(of: isOn.wrappedValue) { _, isOn in
            if isOn { Task { await notifier.askIfNeeded() } }
        }
    }

    private var footer: some View {
        HStack {
            Text("AC Control \(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")")
                .font(Theme.Fonts.rowDetail)
                .foregroundStyle(Theme.Colors.textMuted)
            Spacer()
            Button { NSApp.terminate(nil) } label: {
                HStack(spacing: 8) {
                    Text("Quit AC Control")
                    Text("⌘Q")
                        .font(Theme.Fonts.section)
                        .foregroundStyle(Theme.Colors.textMuted)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(SettingsButtonStyle())
        }
        .padding(.top, 13)
        .overlay(alignment: .top) { Theme.Colors.borderSubtle.frame(height: 1) }
    }
}

private extension MenuBarDisplay {
    var title: String {
        switch self {
        case .auto: "Auto"
        case .setTemperature: "Set temp"
        case .roomTemperature: "Room temp"
        case .iconOnly: "Icon only"
        }
    }

    var detail: String {
        switch self {
        case .auto: "Room temperature while the AC is off or in Dry or Fan, set temperature otherwise."
        case .setTemperature: "Always the temperature you’ve set."
        case .roomTemperature: "Always the room’s temperature."
        case .iconOnly: "Just the icon, no number."
        }
    }
}

/// Records and shows the shortcut, with a button to remove it.
private struct ShortcutField: View {
    let shortcut: ShortcutRecorder

    var body: some View {
        HStack(spacing: 6) {
            Button(action: shortcut.start) {
                Text(text).monospacedDigit().kerning(0.24).frame(minWidth: 108)
            }
            .buttonStyle(SettingsButtonStyle(isActive: shortcut.isRecording))
            .accessibilityLabel(
                shortcut.shortcut.map { "Shortcut \($0.spoken), click to change" } ?? "Record shortcut"
            )
            if shortcut.shortcut != nil, !shortcut.isRecording {
                Button(action: shortcut.clear) { Image(.close) }
                    .buttonStyle(SettingsButtonStyle(isSquare: true))
                    .accessibilityLabel("Clear shortcut")
            }
        }
        .onDisappear(perform: shortcut.cancel)
        .onChange(of: text) {
            if shortcut.isRecording || shortcut.isTaken { AccessibilityNotification.Announcement(text).post() }
        }
    }

    private var text: String {
        if shortcut.isRecording { return "Type shortcut…" }
        if shortcut.isTaken { return "Shortcut in use" }
        return shortcut.shortcut?.text ?? "Record Shortcut"
    }
}
