import AppKit
import Testing
@testable import ACControl

/// Settings that no other test sees.
func freshSettings() -> AppSettings { AppSettings(store: UserDefaults(suiteName: UUID().uuidString)!) }

/// Waits for something that should happen soon.
func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<600 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    #expect(condition(), sourceLocation: sourceLocation)
}

func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

/// Tests that need the keyboard or mouse in their window, so they run one at a time.
@Suite(.serialized) enum OnScreenTests {}
