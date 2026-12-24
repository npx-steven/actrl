import Foundation

/// The app's only way to the AC.
///
/// ``HelperClient`` reaches the real AC through the Python helper. `SimulatedClient`, which only
/// Debug builds have, stands in for it in tests and while working on the design.
protocol DeviceClient: AnyObject {
    /// Called with every update from the AC, on the main thread and in order.
    var onEvent: ((DeviceEvent) -> Void)? { get set }

    /// Connects and begins to send updates.
    func start()

    /// Disconnects.
    ///
    /// The commands that are still waiting fail.
    func stop()

    /// Sends a command and waits for the answer.
    ///
    /// - Parameter command: What to do.
    /// - Throws: ``DeviceError`` if the AC or GE refused the command, or if there is no
    ///   connection.
    func send(_ command: Command) async throws
}

/// Why a command failed.
///
/// `Problem.swift` has the words for the user.
struct DeviceError: Error, Equatable {
    /// The kinds of errors that the app tells apart.
    ///
    /// The names are the codes in the helper's messages. `src/ge_ac/service.py` lists them too.
    ///
    /// - `noAnswer`: The AC didn't confirm the change in time.
    /// - `acOffline`: GE can't reach the AC.
    /// - `refused`: GE didn't accept the change.
    /// - `unreachable`: GE can't be reached.
    /// - `loginRefused`: GE didn't accept the email or password.
    /// - `wrongCode`: GE didn't accept the verification code.
    /// - `codeNotSent`: GE wants a code but couldn't send one.
    /// - `termsRequired`: The user has to accept new terms at GE first.
    /// - `keychain`: macOS didn't let the helper save the login, or delete it.
    /// - `stopped`: The helper ended before it answered, or isn't running.
    /// - `other`: Anything else, such as a mistake in the app.
    enum Reason: String, Sendable {
        case noAnswer, acOffline, refused, unreachable
        case loginRefused, wrongCode, codeNotSent, termsRequired, keychain
        case stopped, other
    }

    /// What kind of error it is.
    var reason: Reason
    /// The details, for the log only.
    var details = ""
}
