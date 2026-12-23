import SwiftUI
import WebKit

/// What the 3D model shows, in the numbers its web page uses.
///
/// `Resources/ac-view/ac-bridge.js` is the other side and describes the same values.
struct ACModelState: Equatable {
    /// The kinds of AC that have a model.
    enum Unit: String {
        case portable, window, wall

        /// Picks the model for a kind of AC.
        ///
        /// - Parameter applianceType: The kind, as in ``Capabilities/applianceType``. An unknown
        ///   one looks like a window unit.
        init(applianceType: String) {
            switch applianceType {
            case "portable": self = .portable
            case "split": self = .wall
            default: self = .window
            }
        }
    }

    /// Which AC to draw.
    var unit = Unit.window

    /// Whether it runs.
    ///
    /// That lights its display and moves the air.
    var on = false

    /// The mode by number: Cool, Heat, Dry, Fan.
    var mode = 0
    /// The fan speed by number: Auto, Low, Med, High.
    var fan = 0
    /// Whether the louver moves.
    var swing = false
    /// The digits on the unit, or empty for none.
    var display = ""

    /// The same values with the names the web page expects.
    var arguments: [String: Any] {
        ["type": unit.rawValue, "on": on, "mode": mode, "fan": fan, "swing": swing, "display": display]
    }
}

/// The web page that draws the AC in 3D.
///
/// There is one, kept for as long as the app runs, because loading it takes a moment. It draws only
/// while the popover is open.
@Observable
final class ACModel: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    /// Whether 3D doesn't work here.
    ///
    /// The popover then shows a still picture.
    private(set) var isUnavailable = false

    /// Shows the page.
    @ObservationIgnored lazy var webView: WKWebView = PictureWebView()

    /// What the page should show.
    ///
    /// Kept to send again after the page loads.
    @ObservationIgnored private var state = ACModelState()

    /// Whether the page is ready to take calls.
    @ObservationIgnored private var isLoaded = false
    /// Whether the popover is open.
    @ObservationIgnored private var isOpen = false
    /// How often the page's process has ended by itself.
    @ObservationIgnored private var crashes = 0
    /// Gives up on 3D if the page doesn't load in time.
    @ObservationIgnored private var loadLimit: Task<Void, Never>?

    /// Loads the page.
    ///
    /// - Parameter uses3D: False shows the still pictures, which is what tests use.
    init(uses3D: Bool = true) {
        super.init()
        guard uses3D else {
            isUnavailable = true
            return
        }
        webView.configuration.userContentController.add(self, name: "acModel")
        webView.navigationDelegate = self
        // There is no public way to make a Mac web view see-through.
        webView.setValue(false, forKey: "drawsBackground")
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(powerChanged), name: name, object: nil
            )
        }
        load()
    }

    /// Shows a new state.
    ///
    /// - Parameter new: What the model should show.
    func show(_ new: ACModelState) {
        guard new != state else { return }
        state = new
        if isLoaded { run("ac.setState(value)", new.arguments) }
    }

    /// Draws while the popover is open and rests while it is closed.
    ///
    /// - Parameter open: Whether the popover is open.
    func setOpen(_ open: Bool) {
        isOpen = open
        if isLoaded { run("ac.setActive(value)", open) }
    }

    /// Loads the page from inside the app, with a time limit.
    private func load() {
        isLoaded = false
        guard let page = Bundle.main.url(forResource: "ac-view", withExtension: "html", subdirectory: "ac-view")
        else {
            isUnavailable = true
            return
        }
        webView.loadFileURL(page, allowingReadAccessTo: page.deletingLastPathComponent())
        loadLimit?.cancel()
        loadLimit = Task { [weak self] in
            try? await Task.sleep(for: .seconds(15))
            if !Task.isCancelled, let self, !isLoaded { isUnavailable = true }
        }
    }

    /// Calls a function of the page.
    ///
    /// - Parameters:
    ///   - script: The call, which uses `value` for its argument.
    ///   - value: The argument.
    private func run(_ script: String, _ value: Any) {
        webView.callAsyncJavaScript(script, arguments: ["value": value], in: nil, in: .page)
    }

    /// Reacts to Low Power Mode and to a Mac that gets warm.
    ///
    /// macOS can call this on any thread, so it goes to the main one first.
    @objc nonisolated private func powerChanged() {
        Task { @MainActor in if isLoaded { updateLowPower() } }
    }

    /// Asks the page for still pictures while the Mac saves power or is hot.
    private func updateLowPower() {
        let mac = ProcessInfo.processInfo
        run("ac.setLowPower(value)", mac.isLowPowerModeEnabled || mac.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }

    // The page says "loaded" when it can take calls, and then "ready" or "unavailable".
    func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
        switch (message.body as? [String: Any])?["type"] as? String {
        case "loaded":
            isLoaded = true
            updateLowPower()
            run("ac.init(value)", state.arguments)
            run("ac.setActive(value)", isOpen)
        case "ready": isUnavailable = false
        case "unavailable": isUnavailable = true
        default: break
        }
    }

    // The page runs in a process of its own, which can end. Load it again, but not forever.
    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        crashes += 1
        if crashes < 4 { load() } else { isUnavailable = true }
    }
}

/// A web view only for looking at and dragging.
///
/// It never takes the keyboard or shows a web page's menu.
private final class PictureWebView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) { menu.removeAllItems() }
}

/// Puts the 3D model in a SwiftUI view.
struct ACModelView: NSViewRepresentable {
    /// The page to show.
    let model: ACModel

    func makeNSView(context: Context) -> WKWebView { model.webView }
    // Nothing to do here: ACModel tells the page about changes itself.
    func updateNSView(_: WKWebView, context: Context) {}
}
