import Foundation
import Observation

/// Logging in to SmartHQ: email and password first, then the code GE sends.
///
/// ``LoginSheet`` shows this. The password goes only to the helper and is forgotten when the login
/// closes.
@Observable
final class LoginFlow {
    /// What the user is asked for: the login details or the code.
    enum Step {
        case details, code
    }

    /// Where the login is, or nil while none is open.
    private(set) var step: Step?
    /// Whether the app is waiting for GE.
    private(set) var isWorking = false
    /// What went wrong last and what to do about it, or nil.
    private(set) var error: String?

    /// What the user typed as the email address.
    var email = ""
    /// What the user typed as the password.
    var password = ""
    /// Where the account is: "US" or "EU".
    var region = "US"
    /// What the user typed as the verification code.
    var code = ""

    /// The way to the helper.
    @ObservationIgnored private let client: any DeviceClient
    /// Counts the logins, so a late answer to an old one can be recognized and ignored.
    @ObservationIgnored private var attempt = 0

    /// Creates a login that isn't open yet.
    ///
    /// - Parameter client: The way to the helper.
    init(client: any DeviceClient) { self.client = client }

    /// Whether the user has filled in enough for ``next()``.
    var canContinue: Bool {
        guard !isWorking else { return false }
        return switch step {
        case .details: !email.trimmed.isEmpty && !password.isEmpty
        case .code: !code.trimmed.isEmpty
        case nil: false
        }
    }

    /// Starts a login by asking for the details.
    ///
    /// - Parameter account: The account to fill in, if there is one.
    func open(account: Account?) {
        guard step == nil else { return }
        email = account?.email ?? email
        region = account?.region ?? region
        error = nil
        step = .details
    }

    /// Sends what the user typed.
    func next() {
        guard canContinue else { return }
        error = nil
        isWorking = true
        switch step {
        case .details: logIn()
        case .code: sendCode()
        case nil: break
        }
    }

    /// Closes the login, and tells the helper to stop it if it has begun.
    func cancel() {
        guard step != nil else { return }
        let wasAsked = isWorking || step == .code
        close()
        if wasAsked { Task { try? await client.send(.cancelLogin) } }
    }

    /// Asks the user for the code that GE just sent.
    ///
    /// GE asks again after a wrong one.
    func codeNeeded() {
        guard step != nil else { return }
        step = .code
        isWorking = false
    }

    /// Sends the email and password.
    ///
    /// The answer comes when the whole login is done, so also after the code.
    private func logIn() {
        attempt += 1
        let attempt = attempt
        Task {
            do {
                try await client.send(.login(email: email.trimmed, password: password, region: region))
                if attempt == self.attempt { close() }
            } catch {
                guard attempt == self.attempt else { return }
                fail(error)
                step = .details
            }
        }
    }

    /// Sends the code.
    ///
    /// If the code is right, there is nothing more to do here: the answer to ``logIn()`` closes the
    /// login.
    private func sendCode() {
        let attempt = attempt, code = code.trimmed
        Task {
            do {
                try await client.send(.loginCode(code))
            } catch {
                if attempt == self.attempt { fail(error) }
            }
        }
    }

    /// Shows what went wrong and lets the user try again.
    ///
    /// What the user typed stays, so a small mistake is quick to correct.
    ///
    /// - Parameter error: Why the command failed.
    private func fail(_ error: any Error) {
        self.error = (error as? DeviceError ?? DeviceError(reason: .other)).loginAdvice
        isWorking = false
    }

    /// Closes the login and forgets the password and the code.
    private func close() {
        attempt += 1
        step = nil
        isWorking = false
        error = nil
        password = ""
        code = ""
    }
}

private extension String {
    /// The text without spaces and line breaks around it, which pasting often adds.
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
