import Foundation
import Observation

/// Logging in to SmartHQ: email and password first, then the code GE sends.
@Observable
final class LoginFlow {
    enum Step {
        case details, code
    }

    /// Nil while no login is open.
    private(set) var step: Step?
    private(set) var isWorking = false
    private(set) var error: String?

    var email = ""
    var password = ""
    var region = "US"
    var code = ""

    @ObservationIgnored private let client: any DeviceClient
    @ObservationIgnored private var attempt = 0

    init(client: any DeviceClient) { self.client = client }

    var canContinue: Bool {
        guard !isWorking else { return false }
        return switch step {
        case .details: !email.trimmed.isEmpty && !password.isEmpty
        case .code: !code.trimmed.isEmpty
        case nil: false
        }
    }

    func open(account: Account?) {
        guard step == nil else { return }
        email = account?.email ?? email
        region = account?.region ?? region
        error = nil
        step = .details
    }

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

    func cancel() {
        guard step != nil else { return }
        let wasAsked = isWorking || step == .code
        close()
        if wasAsked { Task { try? await client.send(.cancelLogin) } }
    }

    /// GE wants a code. It asks again after a wrong one.
    func codeNeeded() {
        guard step != nil else { return }
        step = .code
        isWorking = false
    }

    /// Ends when the whole login does, so also after the code.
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

    private func sendCode() {
        let attempt = attempt, code = code.trimmed
        self.code = ""
        Task {
            do {
                try await client.send(.loginCode(code))
            } catch {
                if attempt == self.attempt { fail(error) }
            }
        }
    }

    private func fail(_ error: any Error) {
        self.error = (error as? DeviceError)?.message ?? error.localizedDescription
        isWorking = false
    }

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
    var trimmed: String { trimmingCharacters(in: .whitespacesAndNewlines) }
}
