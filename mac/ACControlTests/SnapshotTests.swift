import AppKit
import SwiftUI
import Testing
@testable import ACControl

/// Checks the popover's size in every state, and saves pictures to compare with
/// the design when TEST_RUNNER_SNAPSHOTS names a folder.
struct SnapshotTests {
    private struct Shot {
        var name: String
        var preset = SimulatedClient.Preset.full
        var unit = TemperatureUnit.fahrenheit
        var height = 719.5
        var isMacOnline = true
        var change: (inout ACState) -> Void = { _ in }
        var press: ((AppModel) -> Void)?
    }

    private static let shots = [
        Shot(name: "on-cool"),
        Shot(name: "on-cool-celsius", unit: .celsius),
        Shot(name: "on-heat") { $0.mode = .heat },
        Shot(name: "on-dry") { $0.mode = .dry },
        Shot(name: "on-fan") { $0.mode = .fan },
        Shot(name: "off") { $0.on = false },
        Shot(name: "limit-max-86") { $0.target = 86 },
        Shot(name: "limit-min-61") { $0.target = 61 },
        Shot(name: "features-on") { $0.sleep = true; $0.swing = true },
        Shot(name: "limited", preset: .limited, height: 719.5),
        Shot(name: "window", preset: .window),
        Shot(name: "wall", preset: .wall),
        Shot(name: "no-room", preset: .noRoom),
        Shot(name: "no-fan", preset: .noFans, height: 647.5),
        Shot(name: "no-features", preset: .noFeatures, height: 647.5),
        Shot(name: "cool-only", preset: .coolOnly, height: 575.5),
        Shot(name: "my-ac", preset: .portable, height: 647.5),
        Shot(name: "my-ac-off", preset: .portable, height: 647.5) { $0.on = false },
        Shot(name: "offline", preset: .offline),
        Shot(name: "logged-out", preset: .loggedOut, height: 471),
        Shot(name: "login-expired", preset: .loginExpired, height: 471),
        Shot(name: "ac-offline", preset: .acOffline),
        Shot(name: "mac-offline", preset: .offline, isMacOnline: false),
        Shot(name: "helper-stopped", preset: .stopped),
        Shot(name: "no-ac", preset: .noAppliance, height: 471),
        Shot(name: "failed-mode", preset: .refusing, press: { $0.pick(.dry) }),
        Shot(name: "failed-power", preset: .refusing, press: { $0.togglePower() }),
        Shot(name: "unknown-values") { $0 = ACState(on: true) },
    ]

    @Test func popoverInEveryState() async throws {
        for shot in Self.shots { try await check(shot) }
    }

    private func check(_ shot: Shot) async throws {
        let settings = freshSettings()
        settings.unit = shot.unit
        let client = SimulatedClient(shot.preset)
        client.report(shot.change)
        client.answerTime = .milliseconds(1)
        let model = AppModel(client: client, settings: settings)
        model.start()
        model.networkChanged(isOnline: shot.isMacOnline)
        if let press = shot.press {
            press(model)
            await eventually { model.status == .failed }
        }
        let renderer = ImageRenderer(content: PopoverView(model: model, picture: ACModel(uses3D: false)))
        renderer.scale = 2
        let image = try #require(renderer.cgImage)
        #expect(Double(image.width) / 2 == 340)
        #expect(abs(Double(image.height) / 2 - shot.height) <= 0.5, "\(shot.name)")
        guard let folder = ProcessInfo.processInfo.environment["SNAPSHOTS"] else { return }
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
        try data?.write(to: URL(filePath: folder).appending(path: "\(shot.name).png"))
    }
}
