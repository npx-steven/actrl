import Foundation
import Observation

/// What the menu bar shows next to the icon.
///
/// With `auto`, the app picks the number that matters now. ``AppModel/menuBarTemperature`` has the
/// rules.
enum MenuBarDisplay: String, CaseIterable {
    case auto, setTemperature, roomTemperature, iconOnly
}

/// The two parts of the Settings window.
enum SettingsPane: String, CaseIterable {
    case general, device
}

/// The app's own choices, kept between launches.
///
/// Each one is saved as soon as it changes. The AC's settings aren't here: they are the AC's own,
/// in ``ACState``.
@Observable
final class AppSettings {
    /// Whether temperatures show in °F or °C.
    var unit: TemperatureUnit { didSet { store.set(unit.rawValue, forKey: "temperatureUnit") } }
    /// What the menu bar shows next to the icon.
    var menuBarDisplay: MenuBarDisplay {
        didSet { store.set(menuBarDisplay.rawValue, forKey: "menuBarDisplay") }
    }

    /// The part of Settings that is open.
    ///
    /// It opens on the last one used.
    var pane: SettingsPane { didSet { store.set(pane.rawValue, forKey: "settingsPane") } }

    /// Whether to tell the user that the filter needs cleaning.
    var notifiesFilter: Bool { didSet { store.set(notifiesFilter, forKey: "notifiesFilter") } }
    /// Whether to tell the user that the AC can't be reached.
    var notifiesConnection: Bool { didSet { store.set(notifiesConnection, forKey: "notifiesConnection") } }
    /// Whether to tell the user that the room has reached the set temperature.
    var notifiesTarget: Bool { didSet { store.set(notifiesTarget, forKey: "notifiesTarget") } }

    /// The names the user gave their ACs, by appliance ID.
    private(set) var customNames: [String: String] { didSet { store.set(customNames, forKey: "customNames") } }

    /// Where the choices are saved.
    ///
    /// Other parts of the app keep small things here too.
    @ObservationIgnored let store: UserDefaults

    /// Reads the saved choices, with a default for each one that is missing.
    ///
    /// - Parameter store: Where the choices are saved. Tests use one of their own.
    init(store: UserDefaults = .standard) {
        self.store = store
        unit = store.string(forKey: "temperatureUnit").flatMap(TemperatureUnit.init) ?? .systemDefault
        menuBarDisplay = store.string(forKey: "menuBarDisplay").flatMap(MenuBarDisplay.init) ?? .auto
        pane = store.string(forKey: "settingsPane").flatMap(SettingsPane.init) ?? .general
        notifiesFilter = store.object(forKey: "notifiesFilter") as? Bool ?? true
        notifiesConnection = store.object(forKey: "notifiesConnection") as? Bool ?? true
        notifiesTarget = store.object(forKey: "notifiesTarget") as? Bool ?? false
        customNames = store.dictionary(forKey: "customNames") as? [String: String] ?? [:]
        // Saved even if it is the default, so it follows the Mac only on the first launch.
        store.set(unit.rawValue, forKey: "temperatureUnit")
    }

    /// Gives an AC a name.
    ///
    /// - Parameters:
    ///   - device: The AC.
    ///   - name: The new name. An empty one, or the model's own, brings back the model name.
    func rename(_ device: Device, to name: String) {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        customNames[device.id] = name.isEmpty || name == device.modelName ? nil : name
    }
}

/// The AC as Settings shows it, which stays known after logging out.
struct Device: Equatable {
    /// GE's ID for this AC.
    var id: String
    /// The name of the model, such as "GE Profile Portable AC".
    var modelName: String
    /// The number of the model, such as "PPHV10WWF", if it is known.
    var modelNumber: String?
}
