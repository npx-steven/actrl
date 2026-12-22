import Foundation
import Observation

/// What the menu bar shows next to the icon.
enum MenuBarDisplay: String, CaseIterable {
    case auto, setTemperature, roomTemperature, iconOnly
}

/// The app's own choices, kept between launches.
@Observable
final class AppSettings {
    var unit: TemperatureUnit { didSet { store.set(unit.rawValue, forKey: "temperatureUnit") } }
    var menuBarDisplay: MenuBarDisplay {
        didSet { store.set(menuBarDisplay.rawValue, forKey: "menuBarDisplay") }
    }

    @ObservationIgnored private let store: UserDefaults

    init(store: UserDefaults = .standard) {
        self.store = store
        unit = store.string(forKey: "temperatureUnit").flatMap(TemperatureUnit.init) ?? .systemDefault
        menuBarDisplay = store.string(forKey: "menuBarDisplay").flatMap(MenuBarDisplay.init) ?? .auto
        // Follow the Mac only on the first launch
        store.set(unit.rawValue, forKey: "temperatureUnit")
    }
}
