import SwiftUI
import WebKit

/// What the 3D model shows, in the numbers its web page uses.
struct ACModelState: Equatable {
    enum Unit: String {
        case portable, window, wall

        init(applianceType: String) {
            switch applianceType {
            case "portable": self = .portable
            case "split": self = .wall
            default: self = .window
            }
        }
    }

    var unit = Unit.window
    var on = false
    var mode = 0  // Cool, Heat, Dry, Fan
    var fan = 0  // Auto, Low, Med, High
    var swing = false
    var display = ""  // the digits on the unit

    var arguments: [String: Any] {
        ["type": unit.rawValue, "on": on, "mode": mode, "fan": fan, "swing": swing, "display": display]
    }
}

/// One web view, kept for as long as the app runs. It draws only while the popover is open.
@Observable
final class ACModel: NSObject, WKScriptMessageHandler, WKNavigationDelegate {
    /// 3D doesn't work here: show the still picture instead.
    private(set) var isUnavailable = false

    @ObservationIgnored lazy var webView: WKWebView = PictureWebView()
    @ObservationIgnored private var state = ACModelState()
    @ObservationIgnored private var isLoaded = false
    @ObservationIgnored private var isOpen = false
    @ObservationIgnored private var crashes = 0
    @ObservationIgnored private var loadLimit: Task<Void, Never>?

    /// Without 3D it shows the still pictures, which is what tests use.
    init(uses3D: Bool = true) {
        super.init()
        guard uses3D else {
            isUnavailable = true
            return
        }
        webView.configuration.userContentController.add(self, name: "acModel")
        webView.navigationDelegate = self
        // There is no public way to make a Mac web view see-through
        webView.setValue(false, forKey: "drawsBackground")
        for name in [Notification.Name.NSProcessInfoPowerStateDidChange, ProcessInfo.thermalStateDidChangeNotification] {
            NotificationCenter.default.addObserver(
                self, selector: #selector(powerChanged), name: name, object: nil
            )
        }
        load()
    }

    func show(_ new: ACModelState) {
        guard new != state else { return }
        state = new
        if isLoaded { run("ac.setState(value)", new.arguments) }
    }

    func setOpen(_ open: Bool) {
        isOpen = open
        if isLoaded { run("ac.setActive(value)", open) }
    }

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

    private func run(_ script: String, _ value: Any) {
        webView.callAsyncJavaScript(script, arguments: ["value": value], in: nil, in: .page)
    }

    @objc nonisolated private func powerChanged() {
        Task { @MainActor in if isLoaded { updateLowPower() } }
    }

    private func updateLowPower() {
        let mac = ProcessInfo.processInfo
        run("ac.setLowPower(value)", mac.isLowPowerModeEnabled || mac.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue)
    }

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

    func webViewWebContentProcessDidTerminate(_: WKWebView) {
        crashes += 1
        if crashes < 4 { load() } else { isUnavailable = true }
    }
}

/// Only for looking at and dragging: it never takes the keyboard or shows a web menu.
private final class PictureWebView: WKWebView {
    override var acceptsFirstResponder: Bool { false }
    override func willOpenMenu(_ menu: NSMenu, with event: NSEvent) { menu.removeAllItems() }
}

struct ACModelView: NSViewRepresentable {
    let model: ACModel

    func makeNSView(context: Context) -> WKWebView { model.webView }
    func updateNSView(_: WKWebView, context: Context) {}
}
