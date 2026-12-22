import AppKit
import SwiftUI
import Testing
import WebKit
@testable import ACControl

/// Runs the real panel on screen for a moment, with a simulated AC.
@Suite(.serialized) struct PopoverPanelTests {
    private func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

    private func makeModel(_ client: SimulatedClient) -> AppModel {
        AppModel(client: client, settings: AppSettings(store: UserDefaults(suiteName: UUID().uuidString)!))
    }

    private func picture(of view: NSView) throws -> Data {
        let bitmap = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }

    @Test func opensAndClosesAgainAndAgain() async {
        let model = makeModel(SimulatedClient(.portable))
        let panel = PopoverPanel(content: PopoverView(model: model, picture: ACModel(uses3D: false)))
        let item = StatusItem {}
        var changes: [Bool] = []
        panel.onOpenChange = { changes.append($0) }
        model.start()
        await wait(100)
        for _ in 0..<3 {
            panel.toggle(under: item.button)
            await wait(50)
            #expect(panel.isVisible && panel.isKeyWindow)
            #expect(panel.frame.size == NSSize(width: 340, height: 648))
            panel.toggle(under: item.button)
            #expect(!panel.isVisible)
            await wait(250)
        }
        #expect(changes == [true, false, true, false, true, false])
    }

    /// The AC's answer comes after the views exist, and often while the panel is closed.
    @Test func showsValuesThatArriveLate() async throws {
        let client = SimulatedClient(.portable)
        let late = makeModel(client), item = StatusItem {}
        let panel = PopoverPanel(content: PopoverView(model: late, picture: ACModel(uses3D: false)))
        late.start()
        panel.toggle(under: item.button)
        await wait(600)
        let first = try picture(of: panel.contentView!)
        panel.hide()
        client.report { $0.target = 81; $0.mode = .cool }
        await wait(250)
        panel.toggle(under: item.button)
        await wait(600)
        let second = try picture(of: panel.contentView!)
        panel.hide()

        for (target, shown) in [(70, first), (81, second)] {
            let client = SimulatedClient(.portable)
            client.report { $0.target = target }
            let early = makeModel(client)
            early.start()
            let panel = PopoverPanel(content: PopoverView(model: early, picture: ACModel(uses3D: false)))
            await wait(250)
            panel.toggle(under: item.button)
            await wait(600)
            #expect(try picture(of: panel.contentView!) == shown, "\(target)°F")
            panel.hide()
        }
    }

    @Test func mousePressesReachTheControls() async throws {
        let client = SimulatedClient(.portable)
        client.answerTime = .milliseconds(20)
        let model = makeModel(client)
        let panel = PopoverPanel(content: PopoverView(model: model, picture: ACModel(uses3D: false)))
        let item = StatusItem {}
        model.start()
        await wait(100)
        panel.toggle(under: item.button)
        defer { panel.hide() }
        await wait(300)

        /// Presses a point measured from the panel's top left, as in the design.
        func press(_ x: Double, _ y: Double, for milliseconds: Int = 30) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try #require(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: panel.frame.height - y), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber,
                    context: nil, eventNumber: 0, clickCount: 1, pressure: 1
                ))
                panel.sendEvent(event)
                await wait(type == .leftMouseDown ? milliseconds : 30)
            }
        }

        try await press(286, 374)  // +
        #expect(model.shownTarget == 71)
        await wait(500)
        #expect(client.commands == [.set(Changes(target: 71))])

        try await press(54, 374, for: 900)  // − held
        let held = try #require(model.shownTarget)
        #expect(held <= 68)
        await wait(500)
        #expect(client.commands.last == .set(Changes(target: held)))
        #expect(client.commands.count == 2)

        try await press(274, 478)  // the Fan tile
        #expect(model.state.mode == .fan && model.pickedMode == .fan)
        try await press(286, 374)  // + does nothing now
        #expect(model.shownTarget == held)
        try await press(284, 566)  // fan speed High
        #expect(model.state.fan == .high)
        try await press(301, 39)  // power
        #expect(!model.isOn)
        await wait(200)
        #expect(client.commands.count == 5)
    }

    @Test func the3DModelDrawsOnASeeThroughBackground() async throws {
        let model = ACModel()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 306, height: 250), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = model.webView
        window.level = .popUpMenu  // a covered web page stops drawing
        window.orderFrontRegardless()
        defer { window.close() }
        model.show(ACModelState(unit: .portable, on: true))
        model.setOpen(true)
        for _ in 0..<50 {
            await wait(200)
            let image = try await model.webView.takeSnapshot(configuration: nil)
            let bitmap = try #require(image.tiffRepresentation.flatMap(NSBitmapImageRep.init))
            let middle = bitmap.colorAt(x: bitmap.pixelsWide / 2, y: bitmap.pixelsHigh / 2)
            if middle?.alphaComponent == 1 {
                #expect(bitmap.colorAt(x: 4, y: 4)?.alphaComponent == 0)
                return
            }
        }
        #expect(model.isUnavailable, "The 3D model never appeared, and the still picture isn't used either")
    }
}
