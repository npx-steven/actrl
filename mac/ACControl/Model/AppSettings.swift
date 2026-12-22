import Foundation
import Observation

/// What the menu bar shows next to the icon.
enum MenuBarDisplay: String, CaseIterable {
    case auto, setTemperature, roomTemperature, iconOnly
}

enum SettingsPane: String, CaseIterable {
    case general, device
}

/// The app's own choices, kept between launches.
@Observable
final class AppSettings {
    var unit: TemperatureUnit { didSet { store.set(unit.rawValue, forKey: "temperatureUnit") } }
    var menuBarDisplay: MenuBarDisplay {
        didSet { store.set(menuBarDisplay.rawValue, forKey: "menuBarDisplay") }
    }
    /// The one Settings opens on: the last one used.
    var pane: SettingsPane { didSet { store.set(pane.rawValue, forKey: "settingsPane") } }

    var notifiesFilter: Bool { didSet { store.set(notifiesFilter, forKey: "notifiesFilter") } }
    var notifiesConnection: Bool { didSet { store.set(notifiesConnection, forKey: "notifiesConnection") } }
    var notifiesTarget: Bool { didSet { store.set(notifiesTarget, forKey: "notifiesTarget") } }

    /// Names the user gave their ACs, by appliance ID.
    private(set) var customNames: [String: String] { didSet { store.set(customNames, forKey: "customNames") } }

    @ObservationIgnored let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        unit = store.string(forKey: "temperatureUnit").flatMap(TemperatureUnit.init) ?? .systemDefault
        menuBarDisplay = store.string(forKey: "menuBarDisplay").flatMap(MenuBarDisplay.init) ?? .auto
        pane = store.string(forKey: "settingsPane").flatMap(SettingsPane.init) ?? .general
        notifiesFilter = store.object(forKey: "notifiesFilter") as? Bool ?? true
        notifiesConnection = store.object(forKey: "notifiesConnection") as? Bool ?? true
        notifiesTarget = store.object(forKey: "notifiesTarget") as? Bool ?? false
        customNames = store.dictionary(forKey: "customNames") as? [String: String] ?? [:]
        // Follow the Mac only on the first launch
        store.set(unit.rawValue, forKey: "temperatureUnit")
    }

    /// An empty name, or the model's own, brings back the model name.
    func rename(_ device: Device, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        customNames[device.id] = name.isEmpty || name == device.modelName ? nil : name
    }
}

/// The AC as Settings shows it. It stays known after logging out.
struct Device: Equatable {
    var id: String
    var modelName: String
    var modelNumber: String?
}
