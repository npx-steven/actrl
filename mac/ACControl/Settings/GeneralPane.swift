import AppKit
import SwiftUI

/// The General part of Settings: everything that is about the app and not the AC.
struct GeneralPane: View {
    /// The app's own choices.
    @Bindable var settings: AppSettings
    /// What the app knows about the AC, which decides the notifications to offer.
    let model: AppModel
    /// The "Open at login" setting.
    @Bindable var loginItem: LoginItem
    /// The shortcut that opens the popover.
    let shortcut: ShortcutRecorder
    /// Whether macOS lets the app send notifications.
    let notifier: Notifier

    var body: some View {
        VStack(spacing: Theme.Space.settings) {
            SettingsSection(title: "Startup") {
                SettingsRow(
                    label: "Open at login",
                    detail: loginItem.didFail
                        ? "Your Mac didn’t allow this change. Make it in System Settings, under Login Items."
                        : "Starts AC Control when you log in to your Mac. On by default."
                ) {
                    HStack(spacing: 10) {
                        if loginItem.didFail {
                            Button("Open Login Items…", action: loginItem.openSystemSettings)
                                .buttonStyle(SettingsButtonStyle())
                        } else if loginItem.needsApproval {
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
                SettingsRow(
                    label: "Open AC Control",
                    detail: shortcut.isBlocked
                        ? "Doesn’t work now, because another app or macOS uses this shortcut."
                        : "Opens the controls from any app."
                ) {
                    ShortcutField(shortcut: shortcut)
                }
            }
            SettingsSection(title: "Notifications") { notifications }
            footer
        }
    }

    /// A switch for each notification that this AC can cause.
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

    /// Makes the row for one notification.
    ///
    /// Turning it on also asks macOS for permission, if the user hasn't been asked yet.
    ///
    /// - Parameters:
    ///   - label: The name of the notification.
    ///   - detail: When it comes.
    ///   - isOn: Whether the user wants it.
    /// - Returns: The row with its switch.
    private func alert(_ label: String, _ detail: String, _ isOn: Binding<Bool>) -> some View {
        SettingsRow(label: label, detail: detail) {
            Toggle(label, isOn: isOn).toggleStyle(SwitchStyle()).accessibilityHint(detail)
        }
        .disabled(notifier.isBlocked)
        .onChange(of: isOn.wrappedValue) { _, isOn in
            if isOn { Task { await notifier.askIfNeeded() } }
        }
    }

    /// The app's version and a button to quit.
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
    /// The text of the choice.
    var title: String {
        switch self {
        case .auto: "Auto"
        case .setTemperature: "Set temp"
        case .roomTemperature: "Room temp"
        case .iconOnly: "Icon only"
        }
    }

    /// What the choice does, shown under the row's name.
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
    /// The shortcut and its recording.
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

    /// What the button says: the shortcut, or how recording a new one is going.
    private var text: String {
        if shortcut.isRecording { return "Type shortcut…" }
        if shortcut.isTaken { return "Shortcut in use" }
        return shortcut.shortcut?.text ?? "Record Shortcut"
    }
}
