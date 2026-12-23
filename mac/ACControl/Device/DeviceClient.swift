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
struct DeviceError: LocalizedError, Equatable {
    /// The reason, written for the user.
    var message: String
    // `localizedDescription` uses this one.
    var errorDescription: String? { message }

    /// The helper ended before it answered, or isn't running.
    static let helperStopped = DeviceError(message: "The connection to the AC stopped")
}
