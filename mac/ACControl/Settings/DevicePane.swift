import SwiftUI

/// The Device part of Settings: the AC and the SmartHQ account.
struct DevicePane: View {
    /// What to show and change.
    let model: AppModel

    /// Whether the window for the new name is open.
    @State private var isRenaming = false
    /// Whether the app is asking if the user really wants to log out.
    @State private var isLoggingOut = false
    /// What the user typed as the new name.
    @State private var newName = ""

    var body: some View {
        VStack(spacing: Theme.Space.settings) {
            card
            SettingsSection(title: "Account") {
                SettingsRow(
                    label: "SmartHQ account",
                    detail: accountText,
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
            Text("ACtrl won’t be able to control \(model.deviceName) until you log in again.")
        }
        .alert("Rename AC", isPresented: $isRenaming) {
            TextField(model.device?.modelName ?? "", text: $newName).accessibilityLabel("AC name")
            Button("Rename") { if let device = model.device { model.settings.rename(device, to: newName) } }
                .keyboardShortcut(.defaultAction)
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This name shows in ACtrl and its notifications. Leave it empty to use the model name.")
        }
        .onChange(of: model.logOutProblem) {
            if let problem = model.logOutProblem { AccessibilityNotification.Announcement(problem.spoken).post() }
        }
        // Keep names to 40 characters, unless the model's own name is longer.
        .onChange(of: newName) {
            let limit = max(40, model.device?.modelName.count ?? 0)
            if newName.count > limit { newName = String(newName.prefix(limit)) }
        }
        // The login decides whether its sheet is open. Closing the sheet cancels the login.
        .sheet(isPresented: Binding { model.login.step != nil } set: { if !$0 { model.login.cancel() } }) {
            LoginSheet(login: model.login)
        }
    }

    /// The AC with its name, its connection and what can be done with it.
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
                    Text(problem?.title ?? model.connection.text)
                        .font(Theme.Fonts.rowDetail)
                        .foregroundStyle(Theme.Colors.textSecondary)
                }
                .padding(.top, 4)
                if let problem {
                    Text(problem.advice)
                        .font(Theme.Fonts.rowDetail)
                        .foregroundStyle(Theme.Colors.textMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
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

    /// Why the AC can't be reached, or nil.
    ///
    /// Being logged out isn't shown here, because the account below says it.
    private var problem: Problem? { model.connection == .loggedOut ? nil : model.connectionProblem }

    /// Who is logged in, or why logging out didn't work.
    private var accountText: String {
        if let problem = model.logOutProblem { return problem.spoken }
        if model.isLoggedIn { return "Signed in as \(model.account?.email ?? "")" }
        // GE ended the login, not the user.
        if model.account != nil, let problem = model.connectionProblem { return "\(problem.advice) Log in again." }
        return "Not signed in"
    }

    /// The color of the dot beside the connection.
    private var dot: Color {
        switch model.connection {
        case .connected: Theme.Colors.connected
        case .connecting: Theme.Colors.busy
        case .offline, .acOffline, .stopped, .noAppliance, .loggedOut: Theme.Colors.offline
        }
    }

    /// The first letter of the account's email address, or a person if nobody is logged in.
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
