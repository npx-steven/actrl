import AppKit
import Testing
@testable import ACControl

/// Settings that no other test sees.
func freshSettings() -> AppSettings { AppSettings(store: MemoryStore()) }

/// Settings that stay in memory, so that tests leave no files in the Preferences folder.
nonisolated final class MemoryStore: UserDefaults {
    private var values: [String: Any] = [:]

    // A name of its own, so that nothing can reach the app's real settings.
    convenience init() { self.init(suiteName: UUID().uuidString)! }

    override func object(forKey key: String) -> Any? { values[key] }
    override func string(forKey key: String) -> String? { values[key] as? String }
    override func data(forKey key: String) -> Data? { values[key] as? Data }
    override func bool(forKey key: String) -> Bool { values[key] as? Bool ?? false }
    override func dictionary(forKey key: String) -> [String: Any]? { values[key] as? [String: Any] }
    override func set(_ value: Any?, forKey key: String) { values[key] = value }
    override func set(_ value: Bool, forKey key: String) { values[key] = value }
    override func removeObject(forKey key: String) { values[key] = nil }
}

/// Waits for something that should happen soon.
func eventually(_ condition: () -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async {
    for _ in 0..<600 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    #expect(condition(), sourceLocation: sourceLocation)
}

func wait(_ milliseconds: Int) async { try? await Task.sleep(for: .milliseconds(milliseconds)) }

/// Tests that need the keyboard or mouse in their window, so they run one at a time.
@Suite(.serialized) enum OnScreenTests {}
