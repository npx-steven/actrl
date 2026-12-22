import AppKit
import Testing
import WebKit
@testable import ACControl

/// Runs the real 3D web page in a window.
struct ACModelTests {
    private func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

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

    /// Counts what the web page really draws.
    @Test func the3DModelOnlyDrawsWhenNeeded() async throws {
        let model = ACModel()
        model.webView.configuration.userContentController.addUserScript(WKUserScript(source: """
            window.draws = 0; window.contexts = 0
            for (const kind of [WebGLRenderingContext, WebGL2RenderingContext]) {
              const draw = kind.prototype.drawElements
              kind.prototype.drawElements = function (...a) { window.draws++; return draw.apply(this, a) }
            }
            const context = HTMLCanvasElement.prototype.getContext, seen = new Set()
            HTMLCanvasElement.prototype.getContext = function (...a) {
              const made = context.apply(this, a)
              if (/webgl/.test(a[0]) && !seen.has(this)) { seen.add(this); window.contexts++ }
              return made
            }
            """, injectionTime: .atDocumentStart, forMainFrameOnly: true))
        model.webView.reload()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 306, height: 250), styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.level = .popUpMenu
        window.contentView = model.webView
        window.orderFrontRegardless()
        defer { window.close() }

        func read(_ value: String) async throws -> Int {
            try #require(try await model.webView.evaluateJavaScript("window.\(value) ?? 0") as? Int)
        }
        func draws(for milliseconds: Int) async throws -> Int {
            let before = try await read("draws")
            await wait(milliseconds)
            return try await read("draws") - before
        }

        model.show(ACModelState(unit: .portable, on: true))
        model.setOpen(true)
        for _ in 0..<50 where try await read("draws") == 0 { await wait(100) }
        #expect(try await draws(for: 1000) > 0, "on")

        model.setOpen(false)
        await wait(200)
        #expect(try await draws(for: 1000) == 0, "closed")

        for _ in 0..<20 {
            model.setOpen(true)
            await wait(20)
            model.setOpen(false)
        }
        await wait(200)
        #expect(try await read("contexts") == 1, "one model")
        #expect(try await draws(for: 500) == 0, "closed again")

        model.show(ACModelState(unit: .portable, on: false))
        model.setOpen(true)
        await wait(5000)
        #expect(try await draws(for: 1000) == 0, "off and settled")

        for unit in [ACModelState.Unit.window, .wall] {
            model.show(ACModelState(unit: unit, on: true))
            await wait(300)
            #expect(try await draws(for: 500) > 0, "\(unit)")
        }
        #expect(!model.isUnavailable)
    }
}
