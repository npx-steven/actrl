import AppKit
import Carbon.HIToolbox
import SwiftUI
import Testing
@testable import ACControl

/// Presses real keys in the real popover and Settings window.
extension OnScreenTests { @Suite struct KeyboardTests {
    private final class Target: NSObject {
        var opened = 0
        @objc func open() { opened += 1 }
    }

    private static let arrows: [Int: Int] = [
        kVK_LeftArrow: NSLeftArrowFunctionKey, kVK_RightArrow: NSRightArrowFunctionKey,
        kVK_UpArrow: NSUpArrowFunctionKey, kVK_DownArrow: NSDownArrowFunctionKey,
    ]

    private func press(_ code: Int, _ character: String = "", _ flags: NSEvent.ModifierFlags = [], in window: NSWindow) async {
        let text = Self.arrows[code].map { String(UnicodeScalar(UInt16($0))!) } ?? character
        for type in [NSEvent.EventType.keyDown, .keyUp] {
            NSApp.sendEvent(NSEvent.keyEvent(
                with: type, location: .zero, modifierFlags: flags.union(Self.arrows[code] == nil ? [] : [.function, .numericPad]),
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: UInt16(code)
            )!)
            await wait(30)
        }
        await wait(60)
    }

    private struct Popover {
        let client = SimulatedClient(.portable), visit = PopoverVisit(), item = StatusItem {}
        let model: AppModel, panel: PopoverPanel

        init() {
            client.answerTime = .milliseconds(10)
            model = AppModel(client: client, settings: freshSettings())
            panel = PopoverPanel(content: PopoverView(model: model, picture: ACModel(uses3D: false), visit: visit))
            panel.onOpenChange = { [visit] in visit.isOpen = $0 }
            model.start()
        }

        func open(byShortcut: Bool) async {
            await wait(250)
            visit.isByShortcut = byShortcut
            panel.toggle(under: item.button)
            await wait(300)
        }
    }

    @Test func theShortcutPutsTheKeyboardOnPower() async {
        let popover = Popover(), model = popover.model
        await popover.open(byShortcut: true)
        #expect(model.isOn)
        await press(kVK_Space, " ", in: popover.panel)
        #expect(!model.isOn, "Space")
        await press(kVK_Return, "\r", in: popover.panel)
        #expect(model.isOn, "Return")
        await press(kVK_Escape, "\u{1b}", in: popover.panel)
        #expect(!popover.panel.isVisible, "Esc")

        await popover.open(byShortcut: false)
        await press(kVK_Space, " ", in: popover.panel)
        #expect(model.isOn, "a click puts the keyboard nowhere")
        popover.panel.hide()
    }

    @Test func everythingWorksWithTheKeyboard() async {
        let popover = Popover(), model = popover.model, panel = popover.panel
        await popover.open(byShortcut: true)
        defer { panel.hide() }
        await press(kVK_Tab, "\t", in: panel)  // −
        await press(kVK_UpArrow, in: panel)
        await press(kVK_RightArrow, in: panel)
        #expect(model.shownTarget == 72)
        await press(kVK_DownArrow, in: panel)
        #expect(model.shownTarget == 71)
        await press(kVK_Space, " ", in: panel)
        #expect(model.shownTarget == 70)
        await press(kVK_Tab, "\t", in: panel)  // +
        await press(kVK_Return, "\r", in: panel)
        #expect(model.shownTarget == 71)

        await press(kVK_Tab, "\t", in: panel)  // Cool
        await press(kVK_RightArrow, in: panel)
        await press(kVK_RightArrow, in: panel)
        await press(kVK_RightArrow, in: panel)  // stays on Fan
        #expect(model.state.mode == .cool, "arrows choose nothing")
        await press(kVK_LeftArrow, in: panel)
        await press(kVK_Return, "\r", in: panel)
        #expect(model.state.mode == .dry)
        await press(kVK_UpArrow, in: panel)
        #expect(model.shownTarget == 71, "the temperature has no focus now")

        await press(kVK_Tab, "\t", in: panel)  // Fan
        await press(kVK_Tab, "\t", in: panel)  // Auto
        await press(kVK_RightArrow, in: panel)
        await press(kVK_Space, " ", in: panel)
        #expect(model.state.fan == model.capabilities?.fanSpeeds[1])
    }

    /// The power button does nothing then, so the keyboard goes to the button that helps.
    @Test func withoutAConnectionTheKeyboardIsOnTheSolution() async {
        let popover = Popover(), model = popover.model
        popover.client.connect(.acOffline)
        await popover.open(byShortcut: true)
        defer { popover.panel.hide() }
        await press(kVK_Space, " ", in: popover.panel)
        await eventually { model.connection == .connected }
        #expect(popover.client.commands == [.reconnect])
        await wait(300)
        await press(kVK_Space, " ", in: popover.panel)
        #expect(!model.isOn, "the keyboard moved on to the power button")
    }

    @Test func aFailureCanBeClosedWithTheKeyboard() async {
        let popover = Popover(), model = popover.model, panel = popover.panel
        await popover.open(byShortcut: true)
        defer { panel.hide() }
        popover.client.refusal = .noAnswer
        await press(kVK_Space, " ", in: panel)
        await eventually { model.problem != nil }
        await wait(300)
        #expect(model.isOn, "the AC is still on")
        await press(kVK_Tab, "\t", in: panel)  // ×
        await press(kVK_Return, "\r", in: panel)
        #expect(model.problem == nil && popover.client.commands.count == 1)
    }

    @Test func aFailureCanBeTriedAgainWithTheKeyboard() async {
        let popover = Popover(), model = popover.model, panel = popover.panel
        await popover.open(byShortcut: true)
        defer { panel.hide() }
        popover.client.refusal = .noAnswer
        await press(kVK_Space, " ", in: panel)
        await eventually { model.problem != nil }
        await wait(300)
        popover.client.refusal = nil
        await press(kVK_Tab, "\t", in: panel)  // ×
        await press(kVK_Tab, "\t", in: panel)  // Try Again
        await press(kVK_Return, "\r", in: panel)
        await eventually { model.status == .connected && !model.isOn }
        #expect(popover.client.commands.count == 2)
    }

    @Test func menuShortcutsWorkInThePopover() async {
        let old = NSApp.mainMenu, target = Target()
        NSApp.mainMenu = MainMenu.make(settings: #selector(Target.open), target: target)
        defer { NSApp.mainMenu = old }
        let popover = Popover()
        await popover.open(byShortcut: false)
        await press(kVK_ANSI_Comma, ",", .command, in: popover.panel)
        #expect(target.opened == 1)
        popover.panel.hide()
    }
}}

struct ConnectionNewsTests {
    @Test func onlyFindingTheACAgainIsSaid() {
        var news = ConnectionNews()
        let said = [Connection.connecting, .connected, .connecting, .connected, .offline, .connecting, .connected, .loggedOut]
            .map { news.text(for: $0) }
        #expect(said == [nil, nil, nil, nil, nil, nil, "Connected", nil])
    }
}
