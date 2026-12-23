import SwiftUI

/// Every color, size and timing of the design.
///
/// Views use these names instead of raw values, so a value has to change in only one place.
enum Theme {
    /// The colors.
    ///
    /// The app is always dark, so there are no light versions.
    enum Colors {
        /// The background of the popover and of Settings.
        static let surface = Color.black
        /// Cards, tiles and other shapes on the background.
        static let raised = Color.white.opacity(0.05)
        /// Buttons that stand on a card.
        static let raisedStrong = Color.white.opacity(0.07)
        /// A − or + button that does nothing now.
        static let disabledFill = Color.white.opacity(0.025)

        /// The edge of cards, tiles and the popover while the AC is off, and the line above a
        /// footer.
        static let borderSubtle = white(0.09, increasedContrast: 0.14)
        /// The edge of round buttons and the help tag.
        static let borderMedium = white(0.12, increasedContrast: 0.18)
        /// The edge of the popover while the AC is on, and of buttons in Settings.
        static let borderStrong = white(0.14, increasedContrast: 0.24)
        /// The line between two rows in Settings.
        static let divider = Color.white.opacity(0.07)
        /// The circle behind the account's letter.
        static let avatar = Color.white.opacity(0.10)
        /// The ring around the shortcut button while it records.
        static let focusRing = Color.white.opacity(0.18)
        /// The edge of a − or + button that does nothing now.
        static let borderDisabled = Color.white.opacity(0.04)

        /// Whatever is selected or on.
        static let accent = Color.white
        /// Text and icons on white.
        static let onAccent = Color.black

        /// The most important text, such as temperatures and names.
        static let textPrimary = Color(hex: 0xF2F0EC)
        /// Text and icons that aren't selected, and the status.
        static let textSecondary = Color(hex: 0xC9C9CF)
        /// Headings of sections and the unit beside the temperature.
        static let textTertiary = Color(hex: 0xA6A6AE)
        /// Explanations in Settings.
        static let textMuted = Color(hex: 0x8E8E96)
        /// The text of the help tag.
        static let textTooltip = Color(hex: 0xE6E6EA)

        /// The status dot when all is well.
        static let connected = Color(hex: 0x7FD49B)
        /// The status dot while connecting or sending.
        static let busy = Color(hex: 0xE8C86A)
        /// The status dot when the AC can't be reached or a change failed.
        static let offline = Color(hex: 0x8E8E96)

        /// Behind the gear, under the pointer.
        static let ghostHover = Color.white.opacity(0.08)
        /// A − or + button under the pointer.
        static let stepperHover = Color.white.opacity(0.11)
        /// A − or + button while pressed.
        static let stepperPressed = Color.white.opacity(0.18)
        /// A button in Settings under the pointer.
        static let buttonHover = Color.white.opacity(0.12)
        /// A switch that is off.
        static let switchOff = Color.white.opacity(0.16)
        /// The background of the help tag.
        static let tooltip = Color(hex: 0x26262A).opacity(0.97)

        /// The silver light from below.
        ///
        /// See ``BottomGlow``.
        static let glow = Color(hex: 0xC8CCD6)

        /// Makes a white that is stronger when Increase Contrast is on in System Settings.
        ///
        /// - Parameters:
        ///   - opacity: How strong it normally is, from 0 to 1.
        ///   - increasedContrast: How strong it is with Increase Contrast.
        /// - Returns: A color that changes with the setting.
        private static func white(_ opacity: Double, increasedContrast: Double) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let isIncreased = appearance.bestMatch(from: [.darkAqua, .accessibilityHighContrastDarkAqua])
                    == .accessibilityHighContrastDarkAqua
                return NSColor(white: 1, alpha: isIncreased ? increasedContrast : opacity)
            })
        }
    }

    /// The fonts, all from the Mac's system font.
    ///
    /// The sizes that have a name of their own are also needed to center text. See
    /// `trimmedToCapitals(fontSize:)`.
    enum Fonts {
        /// The size of the set temperature.
        static let temperatureSize: CGFloat = 44
        /// The size of the unit beside it.
        static let unitSize: CGFloat = 16
        /// The size of text on tiles and buttons.
        static let labelSize: CGFloat = 12
        /// The size of headings, chips and explanations.
        static let smallSize: CGFloat = 11

        /// The set temperature.
        ///
        /// All its digits are equally wide, so they stay in place.
        static let temperature = Font.system(size: temperatureSize, weight: .semibold).monospacedDigit()

        /// The unit beside the set temperature.
        static let unit = Font.system(size: unitSize, weight: .medium)
        /// The word "Room" at the top of the popover.
        static let room = Font.system(size: 13, weight: .medium)
        /// The room's temperature.
        static let roomValue = Font.system(size: 13, weight: .bold)
        /// Headings of sections.
        static let section = Font.system(size: smallSize, weight: .medium)
        /// Mode tiles, fan speeds and the account's letter.
        static let tile = Font.system(size: labelSize, weight: .semibold)
        /// Feature chips and the choices in Settings.
        static let small = Font.system(size: smallSize, weight: .semibold)
        /// The status at the bottom of the popover.
        static let status = Font.system(size: 12)
        /// The help tag.
        static let helpTag = Font.system(size: smallSize, weight: .medium)
        /// What is wrong, at the top of its card.
        static let problemTitle = Font.system(size: 13, weight: .semibold)
        /// The icon beside it.
        static let problemIcon = Font.system(size: 15, weight: .medium)
        /// Buttons in Settings.
        static let button = Font.system(size: labelSize, weight: .medium)
        /// The name of a row in Settings.
        static let rowLabel = Font.system(size: 13, weight: .medium)
        /// The explanation under it.
        static let rowDetail = Font.system(size: smallSize)
        /// The name of the AC in Settings.
        static let deviceName = Font.system(size: 15, weight: .semibold)
    }

    /// How round the corners are.
    enum Radius {
        /// The help tag and the selected choice in Settings.
        static let small: CGFloat = 6
        /// Buttons in Settings.
        static let button: CGFloat = 7
        /// The fan pill, the gear button and the frame around choices in Settings.
        static let medium: CGFloat = 8
        /// Feature chips and the frame around the fan speeds.
        static let large: CGFloat = 10
        /// Cards in Settings.
        static let settingsCard: CGFloat = 12
        /// Mode tiles.
        static let tile: CGFloat = 14
        /// The temperature card.
        static let card: CGFloat = 16
        /// The popover itself.
        static let popover: CGFloat = 18
    }

    /// The sizes that the design fixes.
    enum Size {
        /// The width of the popover.
        ///
        /// Its height follows from what the AC has.
        static let popoverWidth: CGFloat = 340

        /// The space inside the popover's edge: 16 of padding and 1 of border.
        static let popoverInset: CGFloat = 17
        /// The width of the AC's picture, and of everything else in the popover.
        static let modelWidth: CGFloat = 306
        /// The height of the AC's picture.
        static let modelHeight: CGFloat = 250
        /// The width and height of the power, − and + buttons.
        static let round: CGFloat = 44
        /// The height of the temperature card.
        static let temperatureCard: CGFloat = 70
        /// The height of a mode tile, which makes four in a row square.
        static let tileHeight: CGFloat = 70.5
        /// The height of a feature chip.
        static let chipHeight: CGFloat = 38
        /// The height of a fan speed.
        static let segmentHeight: CGFloat = 32
        /// The height of a section's heading.
        static let sectionLabel: CGFloat = 14
        /// The width and height of the area around the gear that can be clicked.
        static let gearButton: CGFloat = 32
        /// How far that area reaches past the footer's row.
        static let gearOutset: CGFloat = 6
    }

    /// The spaces between things.
    enum Space {
        /// Between the sections of the popover.
        static let sections: CGFloat = 14
        /// Between the sections of Settings.
        static let settings: CGFloat = 16
        /// Between a heading and what it is about.
        static let label: CGFloat = 6
        /// Between mode tiles and between feature chips.
        static let grid: CGFloat = 8
        /// Between fan speeds and between choices in Settings.
        static let segments: CGFloat = 2
        /// Between the icon and the name on a mode tile.
        static let tileContent: CGFloat = 9
        /// Above the status at the bottom of the popover.
        static let footerTop: CGFloat = 10
    }

    /// How strongly things show, from 0 to 1.
    enum Opacity {
        /// The controls while the AC is off.
        ///
        /// - Parameter contrast: Whether Increase Contrast is on, which dims less.
        /// - Returns: The opacity.
        static func off(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.7 : 0.5 }

        /// The set temperature while it does nothing, as in Dry and Fan.
        ///
        /// - Parameter contrast: Whether Increase Contrast is on, which dims less.
        /// - Returns: The opacity.
        static func locked(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.45 : 0.3 }

        /// The sign on a − or + button that does nothing now.
        static let disabledGlyph = 0.35
        /// The film grain on the background.
        static let grain = 0.08
    }

    /// The animations and waits.
    ///
    /// Views decide for themselves what to leave out when Reduce Motion is on.
    enum Motion {
        /// A mode tile or feature chip shrinking while pressed.
        static let press = easeOut(0.08)
        /// A − or + button shrinking while pressed.
        static let stepperPress = easeOut(0.09)
        /// The color of a − or + button.
        static let stepperFill = ease(0.12)
        /// The sign on a − or + button getting dimmer.
        static let stepperGlyph = ease(0.2)
        /// The help tag coming and going.
        static let helpTag = ease(0.12)
        /// The set temperature getting dimmer in Dry and Fan.
        static let lock = ease(0.2)
        /// The old digit rolling away.
        static let digitOut = standard(0.24)
        /// The new digit rolling in.
        static let digitIn = standard(0.28)
        /// The digits changing with Reduce Motion, which only fades them.
        static let digitCrossfade = Animation.linear(duration: 0.12)
        /// How many seconds each digit starts after the one to its right.
        static let digitStagger = 0.04
        /// The colors of a mode tile's icon, name and edge.
        static let tileColor = ease(0.2)
        /// The white growing over a selected mode tile.
        static let tileFillIn = standard(0.26)
        /// The white becoming visible as it starts to grow.
        static let tileFadeIn = Animation.linear(duration: 0.08)
        /// The white leaving a mode tile.
        static let tileFillOut = Animation.timingCurve(0.42, 0, 1, 1, duration: 0.15)
        /// The white coming and going with Reduce Motion, which only fades it.
        static let tileFillReduced = ease(0.15)
        /// The pill gliding to another fan speed.
        static let fanPill = standard(0.24)
        /// The color of a fan speed's name, just after the pill starts.
        static let fanLabel = ease(0.2).delay(0.04)
        /// A feature chip turning on or off.
        static let chip = ease(0.18)
        /// The colors of a switch.
        static let switchTrack = ease(0.2)
        /// The knob of a switch sliding over.
        static let switchKnob = standard(0.22)
        /// A choice in Settings being selected.
        static let segment = ease(0.18)
        /// A part of Settings fading in.
        static let pane = easeOut(0.18)
        /// The status dot in Settings changing color.
        static let statusDot = ease(0.2)
        /// The card about a problem appears or goes away.
        static let problem = ease(0.2)

        /// How long the pointer rests on a dimmed button before its help tag shows.
        static let helpTagDelay = Duration.milliseconds(500)
        /// How long a − or + button is held before it starts to repeat.
        static let holdDelay = Duration.milliseconds(420)

        /// Works out the wait between two repeats while a − or + button is held.
        ///
        /// It gets shorter with each repeat, down to 55 milliseconds.
        ///
        /// - Parameter n: How many steps have already been repeated.
        /// - Returns: The wait before the next one.
        static func holdInterval(_ n: Int) -> Duration { .milliseconds(max(55, 160 - 12 * n)) }

        /// Starts fast and settles slowly, for things that move.
        nonisolated static let standardCurve = UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0.2, y: 0.8), endControlPoint: UnitPoint(x: 0.2, y: 1)
        )
        /// Slows down toward the end.
        nonisolated static let easeOutCurve = UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0, y: 0), endControlPoint: UnitPoint(x: 0.58, y: 1)
        )
        /// Starts very fast and settles for a long time, for the turn of the fan icon.
        nonisolated static let fanSpinCurve = UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0.15, y: 0.7), endControlPoint: UnitPoint(x: 0.3, y: 1)
        )

        /// Makes an animation for things that move.
        ///
        /// - Parameter duration: How long it takes, in seconds.
        /// - Returns: The animation.
        private static func standard(_ duration: Double) -> Animation {
            .timingCurve(0.2, 0.8, 0.2, 1, duration: duration)
        }

        /// Makes an animation for colors and opacity.
        ///
        /// - Parameter duration: How long it takes, in seconds.
        /// - Returns: The animation.
        private static func ease(_ duration: Double) -> Animation {
            .timingCurve(0.25, 0.1, 0.25, 1, duration: duration)
        }

        /// Makes an animation that slows down toward the end.
        ///
        /// - Parameter duration: How long it takes, in seconds.
        /// - Returns: The animation.
        private static func easeOut(_ duration: Double) -> Animation {
            .timingCurve(0, 0, 0.58, 1, duration: duration)
        }
    }
}

extension Color {
    /// Creates a color from its web notation.
    ///
    /// - Parameter hex: Red, green and blue, such as `0xF2F0EC`.
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
