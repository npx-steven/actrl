import Foundation

/// The app's only way to the AC: the real helper, or a simulated AC.
protocol DeviceClient: AnyObject {
    /// Called on the main thread, in order.
    var onEvent: ((DeviceEvent) -> Void)? { get set }

    func start()
    func stop()

    /// Returns once the AC accepted the command, and throws if it didn't.
    func send(_ command: Command) async throws
}

struct DeviceError: LocalizedError, Equatable {
    var message: String
    var errorDescription: String? { message }

    static let helperStopped = DeviceError(message: "The connection to the AC stopped")
}
