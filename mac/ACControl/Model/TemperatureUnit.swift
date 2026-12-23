import Foundation

/// How temperatures are shown.
///
/// The AC and the helper always use °F. Only what the user sees is converted.
enum TemperatureUnit: String, CaseIterable {
    case fahrenheit, celsius

    /// The unit this Mac uses, for the first launch.
    static var systemDefault: Self {
        UnitTemperature(forLocale: .current) == .celsius ? .celsius : .fahrenheit
    }

    /// The unit as shown, such as "°F".
    var symbol: String { self == .fahrenheit ? "°F" : "°C" }
    /// The unit as VoiceOver says it.
    var spokenName: String { self == .fahrenheit ? "degrees Fahrenheit" : "degrees Celsius" }

    /// Converts a temperature from the AC to the whole number to show.
    ///
    /// - Parameter fahrenheit: A temperature in °F.
    /// - Returns: The rounded number in this unit.
    func shown(_ fahrenheit: Double) -> Int {
        Int((self == .fahrenheit ? fahrenheit : (fahrenheit - 32) * 5 / 9).rounded())
    }

    /// Converts the AC's lowest and highest temperature to the numbers to show.
    ///
    /// - Parameter range: The limits in °F.
    /// - Returns: The limits in this unit. For example, 61 to 86 °F is 16 to 30 °C.
    func limits(_ range: ClosedRange<Int>) -> ClosedRange<Int> {
        shown(Double(range.lowerBound))...shown(Double(range.upperBound))
    }

    /// Converts a shown number to the temperature to send.
    ///
    /// A °C number doesn't always have an exact °F one, so the lowest and highest number stand for
    /// the AC's exact limits.
    ///
    /// - Parameters:
    ///   - shown: A number in this unit.
    ///   - range: The AC's limits in °F.
    /// - Returns: The closest temperature in °F that the AC accepts.
    func fahrenheit(_ shown: Int, in range: ClosedRange<Int>) -> Int {
        let limits = limits(range)
        if shown <= limits.lowerBound { return range.lowerBound }
        if shown >= limits.upperBound { return range.upperBound }
        guard self == .celsius else { return shown }
        let converted = Int((Double(shown) * 9 / 5 + 32).rounded())
        return min(max(converted, range.lowerBound), range.upperBound)
    }
}
