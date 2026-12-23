import SwiftUI

/// The big set temperature, with digits that roll.
///
/// Digits that change roll up when the temperature rises and down when it falls. Each digit has a
/// slot, which for a moment holds both the old digit on its way out and the new one on its way in.
struct RollingNumber: View {
    /// A value with its unit.
    ///
    /// A change of unit doesn't roll, because the temperature is the same.
    private struct Reading: Equatable {
        /// The number, or nil if it isn't known.
        var value: Int?
        /// The unit of the number.
        var unit: TemperatureUnit
    }

    /// One digit in a slot, with its movement.
    private struct Glyph: Identifiable {
        /// Tells apart two digits that look the same.
        let id = UUID()
        /// The digit, or a dash for an unknown value.
        let character: Character
        /// Where it comes from: +1 from below, -1 from above, or nil if it is simply there.
        var entersFrom: CGFloat?
        /// Where it goes, with the same meaning, or nil while it stays.
        var leavesTo: CGFloat?
        /// How long it waits before it moves, in seconds.
        var delay = 0.0
    }

    /// The value to show.
    private let reading: Reading
    /// The value the slots hold, which can be older than ``reading``.
    @State private var shown: Reading
    /// The digits on screen, one list for each place.
    @State private var slots: [[Glyph]]

    /// Creates the number without any movement.
    ///
    /// - Parameters:
    ///   - value: The number to show, or nil for two dashes.
    ///   - unit: The unit of the number.
    init(value: Int?, unit: TemperatureUnit) {
        reading = Reading(value: value, unit: unit)
        _shown = State(initialValue: reading)
        _slots = State(initialValue: Self.still(value))
    }

    var body: some View {
        HStack(spacing: -1) {
            ForEach(slots.indices, id: \.self) { index in
                ZStack {
                    ForEach(slots[index]) { glyph in
                        RollingGlyph(
                            character: glyph.character, entersFrom: glyph.entersFrom,
                            leavesTo: glyph.leavesTo, delay: glyph.delay
                        ) { slots[safe: index]?.removeAll { $0.id == glyph.id } }
                    }
                }
            }
        }
        .trimmedToCapitals(fontSize: Theme.Fonts.temperatureSize)
        // Also when it appears, because the value may have changed before that.
        .onChange(of: reading, initial: true) {
            guard shown != reading else { return }
            roll(from: shown, to: reading)
            shown = reading
        }
    }

    /// Makes slots with digits that don't move.
    ///
    /// - Parameter value: The number, or nil for two dashes.
    /// - Returns: One slot for each character.
    private static func still(_ value: Int?) -> [[Glyph]] {
        (value.map(String.init) ?? "––").map { [Glyph(character: $0)] }
    }

    /// Starts the movement from one value to the next.
    ///
    /// It rolls only the digits that differ. If that makes no sense, because the unit or the number
    /// of digits is another, the new value appears at once.
    ///
    /// - Parameters:
    ///   - old: The value on screen.
    ///   - new: The value to show.
    private func roll(from old: Reading, to new: Reading) {
        let digits = Array(new.value.map(String.init) ?? "")
        guard let oldValue = old.value, let newValue = new.value,
            old.unit == new.unit, digits.count == slots.count
        else {
            slots = Self.still(new.value)
            return
        }
        let direction: CGFloat = newValue > oldValue ? 1 : -1
        for (index, digit) in digits.enumerated() where slots[index].last?.character != digit {
            // The ones digit leads.
            let delay = Double(digits.count - 1 - index) * Theme.Motion.digitStagger
            for glyph in slots[index].indices where slots[index][glyph].leavesTo == nil {
                slots[index][glyph].leavesTo = -direction
                slots[index][glyph].delay = delay
            }
            slots[index].append(Glyph(character: digit, entersFrom: direction, delay: delay))
        }
    }
}

/// One digit that can roll in and out.
private struct RollingGlyph: View {
    /// The digit.
    let character: Character

    /// Where it comes from.
    ///
    /// See ``RollingNumber/Glyph/entersFrom``.
    let entersFrom: CGFloat?

    /// Where it goes, or nil while it stays.
    let leavesTo: CGFloat?
    /// How long it waits before it moves, in seconds.
    let delay: Double
    /// Called when it has left, so its slot can forget it.
    let onGone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Whether it has come in, or is on its way.
    @State private var isIn = false
    /// Whether it has left, or is on its way.
    @State private var isOut = false

    /// How far a digit rolls.
    private static let travel = Theme.Fonts.temperatureSize * 0.6

    var body: some View {
        let entering: CGFloat = isIn || entersFrom == nil ? 0 : 1
        let leaving: CGFloat = isOut ? 1 : 0
        let moved = reduceMotion ? 0 : max(entering, leaving)
        Text(String(character))
            .font(Theme.Fonts.temperature)
            .scaleEffect(1 - 0.25 * moved)
            .blur(radius: 4 * moved)
            .offset(y: reduceMotion ? 0 : Self.travel * ((entersFrom ?? 0) * entering + (leavesTo ?? 0) * leaving))
            .opacity((1 - entering) * (1 - leaving))
            .onAppear {
                guard entersFrom != nil else { return }
                withAnimation(reduceMotion ? Theme.Motion.digitCrossfade : Theme.Motion.digitIn.delay(delay)) {
                    isIn = true
                }
            }
            .onChange(of: leavesTo != nil) {
                withAnimation(reduceMotion ? Theme.Motion.digitCrossfade : Theme.Motion.digitOut.delay(delay)) {
                    isOut = true
                } completion: {
                    onGone()
                }
            }
    }
}

private extension Array {
    /// The element at an index, or nil if there is none.
    ///
    /// A digit can finish leaving after its slot has already gone.
    ///
    /// - Parameter index: The place to look at.
    subscript(safe index: Int) -> Element? {
        get { indices.contains(index) ? self[index] : nil }
        set { if indices.contains(index), let newValue { self[index] = newValue } }
    }
}
