import Network

/// Tells whether this Mac has a network connection.
///
/// It can't tell whether the internet behind it works.
final class NetworkWatch {
    /// The part of macOS that knows.
    private let monitor = NWPathMonitor()

    /// Starts watching.
    ///
    /// - Parameter onChange: Called on the main thread with whether there is a network, once at the
    ///   start and after every change.
    init(onChange: @escaping @MainActor @Sendable (Bool) -> Void) {
        monitor.pathUpdateHandler = { path in
            let isOnline = path.status != .unsatisfied
            MainActor.assumeIsolated { onChange(isOnline) }
        }
        monitor.start(queue: .main)
    }

    deinit { monitor.cancel() }
}
