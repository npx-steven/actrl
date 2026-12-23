import Testing
@testable import ACControl

struct TemperatureUnitTests {
    @Test(arguments: [(61.0, 16), (70, 21), (71, 22), (72, 22), (73, 23), (86, 30)])
    func showsCelsius(fahrenheit: Double, celsius: Int) {
        #expect(TemperatureUnit.celsius.shown(fahrenheit) == celsius)
        #expect(TemperatureUnit.fahrenheit.shown(fahrenheit) == Int(fahrenheit))
    }

    @Test(arguments: [(16, 61), (20, 68), (22, 72), (29, 84), (30, 86), (10, 61), (40, 86)])
    func sendsFahrenheit(celsius: Int, fahrenheit: Int) {
        #expect(TemperatureUnit.celsius.fahrenheit(celsius, in: 61...86) == fahrenheit)
    }

    @Test func limits() {
        #expect(TemperatureUnit.celsius.limits(61...86) == 16...30)
        #expect(TemperatureUnit.celsius.limits(64...86) == 18...30)
        #expect(TemperatureUnit.fahrenheit.limits(64...86) == 64...86)
    }

    @Test func everyStepIsReachableAndStaysInRange() {
        for range in [61...86, 64...86, 60...90] {
            for shown in TemperatureUnit.celsius.limits(range) {
                let sent = TemperatureUnit.celsius.fahrenheit(shown, in: range)
                #expect(range.contains(sent))
                #expect(TemperatureUnit.celsius.shown(Double(sent)) == shown)
            }
        }
    }
}
