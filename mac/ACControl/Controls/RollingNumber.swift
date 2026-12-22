import SwiftUI

/// The big set temperature. Digits that change roll up when it rises and down when it falls.
struct RollingNumber: View {
    private struct Reading: Equatable {
        var value: Int?
        var unit: TemperatureUnit
    }

    private struct Glyph: Identifiable {
        let id = UUID()
        let character: Character
        var entersFrom: CGFloat?  // +1 from below, -1 from above
        var leavesTo: CGFloat?
        var delay = 0.0
    }

    private let reading: Reading
    @State private var shown: Reading  // what the slots hold; can be older than `reading`
    @State private var slots: [[Glyph]]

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
        // Also when it appears: the value may have changed before that
        .onChange(of: reading, initial: true) {
            guard shown != reading else { return }
            roll(from: shown, to: reading)
            shown = reading
        }
    }

    private static func still(_ value: Int?) -> [[Glyph]] {
        (value.map(String.init) ?? "––").map { [Glyph(character: $0)] }
    }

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
            // The ones digit leads
            let delay = Double(digits.count - 1 - index) * Theme.Motion.digitStagger
            for glyph in slots[index].indices where slots[index][glyph].leavesTo == nil {
                slots[index][glyph].leavesTo = -direction
                slots[index][glyph].delay = delay
            }
            slots[index].append(Glyph(character: digit, entersFrom: direction, delay: delay))
        }
    }
}

private struct RollingGlyph: View {
    let character: Character
    let entersFrom: CGFloat?
    let leavesTo: CGFloat?
    let delay: Double
    let onGone: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isIn = false
    @State private var isOut = false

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
    subscript(safe index: Int) -> Element? {
        get { indices.contains(index) ? self[index] : nil }
        set { if indices.contains(index), let newValue { self[index] = newValue } }
    }
}
