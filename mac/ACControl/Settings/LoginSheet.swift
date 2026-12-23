import SwiftUI

/// Asks for the SmartHQ login, then for the code GE sends.
///
/// It uses standard Mac controls, so password managers can fill them in.
struct LoginSheet: View {
    /// What the user types and how the login is going.
    @Bindable var login: LoginFlow

    /// The text fields that can have the keyboard.
    private enum Field { case email, password, code }
    /// The text field that has the keyboard.
    @FocusState private var focus: Field?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if login.step == .code { code } else { details }
            if let error = login.error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if login.isWorking { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel", role: .cancel, action: login.cancel).keyboardShortcut(.cancelAction)
                Button(login.step == .code ? "Continue" : "Log In", action: login.next)
                    .keyboardShortcut(.defaultAction)
                    .disabled(!login.canContinue)
            }
        }
        .padding(20)
        .frame(width: 360)
        .onAppear { focus = login.email.isEmpty ? .email : .password }
        .onChange(of: login.step) { if login.step == .code { focus = .code } }
        // The fields lose the keyboard while they are disabled.
        .onChange(of: login.isWorking) {
            if !login.isWorking, login.step != nil { focus = login.step == .code ? .code : .password }
        }
        .onChange(of: login.error) {
            if let error = login.error { AccessibilityNotification.Announcement(error).post() }
        }
    }

    /// The first step: email address, password and region.
    @ViewBuilder private var details: some View {
        heading("Log in to SmartHQ", "Use the email and password from the SmartHQ app. AC Control doesn’t save your password.")
        Form {
            TextField("Email:", text: $login.email).textContentType(.username).focused($focus, equals: .email)
            SecureField("Password:", text: $login.password).textContentType(.password).focused($focus, equals: .password)
            Picker("Region:", selection: $login.region) {
                Text("United States").tag("US")
                Text("Europe").tag("EU")
            }
        }
        .disabled(login.isWorking)
    }

    /// The second step: the verification code.
    @ViewBuilder private var code: some View {
        heading("Enter the code", "GE sent a verification code to you. It can take a minute to arrive.")
        Form {
            TextField("Code:", text: $login.code).textContentType(.oneTimeCode).focused($focus, equals: .code)
        }
        .disabled(login.isWorking)
    }

    /// Makes the text at the top of a step.
    ///
    /// - Parameters:
    ///   - title: What to do.
    ///   - text: What the user should know about it.
    /// - Returns: The title with the text under it.
    private func heading(_ title: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.headline)
            Text(text).font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
