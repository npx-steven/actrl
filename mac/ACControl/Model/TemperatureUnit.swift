import Foundation

/// How temperatures are shown. The AC and the helper always use °F.
enum TemperatureUnit: String, CaseIterable {
    case fahrenheit, celsius

    /// What this Mac uses, for the first launch.
    static var systemDefault: Self {
        UnitTemperature(forLocale: .current) == .celsius ? .celsius : .fahrenheit
    }

    var symbol: String { self == .fahrenheit ? "°F" : "°C" }
    var spokenName: String { self == .fahrenheit ? "degrees Fahrenheit" : "degrees Celsius" }

    /// The whole number to show for a temperature in °F.
    func shown(_ fahrenheit: Double) -> Int {
        Int((self == .fahrenheit ? fahrenheit : (fahrenheit - 32) * 5 / 9).rounded())
    }

    func limits(_ range: ClosedRange<Int>) -> ClosedRange<Int> {
        shown(Double(range.lowerBound))...shown(Double(range.upperBound))
    }

    /// The °F to send for a shown number. The first and last steps are the AC's exact limits.
    func fahrenheit(_ shown: Int, in range: ClosedRange<Int>) -> Int {
        let limits = limits(range)
        if shown <= limits.lowerBound { return range.lowerBound }
        if shown >= limits.upperBound { return range.upperBound }
        guard self == .celsius else { return shown }
        let converted = Int((Double(shown) * 9 / 5 + 32).rounded())
        return min(max(converted, range.lowerBound), range.upperBound)
    }
}
