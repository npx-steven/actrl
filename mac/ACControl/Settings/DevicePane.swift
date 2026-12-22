import SwiftUI

struct DevicePane: View {
    let model: AppModel

    @State private var isRenaming = false
    @State private var isLoggingOut = false
    @State private var newName = ""

    var body: some View {
        VStack(spacing: Theme.Space.settings) {
            card
            SettingsSection(title: "Account") {
                SettingsRow(
                    label: "SmartHQ account",
                    detail: model.isLoggedIn ? "Signed in as \(model.account?.email ?? "")" : "Not signed in",
                    leading: { avatar }
                ) {
                    Button(model.isLoggedIn ? "Log Out…" : "Log In…") {
                        if model.isLoggedIn { isLoggingOut = true } else { model.login.open(account: model.account) }
                    }
                    .buttonStyle(SettingsButtonStyle())
                }
            }
        }
        .alert("Log out of SmartHQ?", isPresented: $isLoggingOut) {
            Button("Log Out", action: model.logOut).keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("AC Control won’t be able to control \(model.deviceName) until you log in again.")
        }
        .alert("Rename AC", isPresented: $isRenaming) {
            TextField(model.device?.modelName ?? "", text: $newName).accessibilityLabel("AC name")
            Button("Rename") { if let device = model.device { model.settings.rename(device, to: newName) } }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This name shows in AC Control and its notifications. Leave it empty to use the model name.")
        }
        .onChange(of: newName) {
            let limit = max(40, model.device?.modelName.count ?? 0)
            if newName.count > limit { newName = String(newName.prefix(limit)) }
        }
        .sheet(isPresented: Binding { model.login.step != nil } set: { if !$0 { model.login.cancel() } }) {
            LoginSheet(login: model.login)
        }
    }

    private var card: some View {
        HStack(spacing: 14) {
            Image(.deviceAcIllustration).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.deviceName)
                    .font(Theme.Fonts.deviceName)
                    .foregroundStyle(Theme.Colors.textPrimary)
                    .lineLimit(1)
                if let number = model.device?.modelNumber {
                    Text("Model \(number)").font(Theme.Fonts.rowDetail).foregroundStyle(Theme.Colors.textMuted)
                }
                HStack(spacing: 6) {
                    Circle()
                        .fill(dot)
                        .frame(width: 7, height: 7)
                        .animation(Theme.Motion.statusDot, value: dot)
                    Text(status).font(Theme.Fonts.rowDetail).foregroundStyle(Theme.Colors.textSecondary)
                }
                .padding(.top, 4)
            }
            .accessibilityElement(children: .combine)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if model.isLoggedIn {
                    Button("Reconnect", action: model.reconnect).disabled(model.connection == .connecting)
                }
                if model.device != nil {
                    Button("Rename…") {
                        newName = model.deviceName
                        isRenaming = true
                    }
                }
            }
            .buttonStyle(SettingsButtonStyle())
        }
        .padding(15)
        .frame(minHeight: 85.5)
        .surface(Theme.Colors.raised, border: Theme.Colors.borderSubtle, radius: Theme.Radius.settingsCard)
    }

    private var status: String {
        switch model.connection {
        case .connected: "Connected"
        case .connecting: "Reconnecting…"
        case .offline: "Offline"
        case .noAppliance: "No air conditioner found"
        case .loggedOut: "Logged out"
        }
    }

    private var dot: Color {
        switch model.connection {
        case .connected: Theme.Colors.connected
        case .connecting: Theme.Colors.busy
        case .offline, .noAppliance, .loggedOut: Theme.Colors.offline
        }
    }

    private var avatar: some View {
        Group {
            if model.isLoggedIn, let letter = model.account?.email.first {
                Text(letter.uppercased())
            } else {
                Image(systemName: "person.fill")
            }
        }
        .font(Theme.Fonts.tile)
        .foregroundStyle(Theme.Colors.textPrimary)
        .frame(width: 30, height: 30)
        .background(Theme.Colors.avatar, in: .circle)
        .accessibilityHidden(true)
    }
}
