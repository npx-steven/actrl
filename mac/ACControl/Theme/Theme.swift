import SwiftUI

/// Every color, size and timing, from design-handoff/tokens/ac-control.tokens.json.
/// Screens use these names, never raw values.
enum Theme {
    enum Colors {
        static let surface = Color.black
        static let raised = Color.white.opacity(0.05)
        static let raisedStrong = Color.white.opacity(0.07)
        static let disabledFill = Color.white.opacity(0.025)

        static let borderSubtle = white(0.09, increasedContrast: 0.14)
        static let borderMedium = white(0.12, increasedContrast: 0.18)
        static let borderStrong = white(0.14, increasedContrast: 0.24)
        static let divider = Color.white.opacity(0.07)
        static let avatar = Color.white.opacity(0.10)
        static let focusRing = Color.white.opacity(0.18)
        static let borderDisabled = Color.white.opacity(0.04)

        static let accent = Color.white
        static let onAccent = Color.black

        static let textPrimary = Color(hex: 0xF2F0EC)
        static let textSecondary = Color(hex: 0xC9C9CF)
        static let textTertiary = Color(hex: 0xA6A6AE)
        static let textMuted = Color(hex: 0x8E8E96)
        static let textTooltip = Color(hex: 0xE6E6EA)

        static let connected = Color(hex: 0x7FD49B)
        static let busy = Color(hex: 0xE8C86A)
        static let offline = Color(hex: 0x8E8E96)

        static let ghostHover = Color.white.opacity(0.08)
        static let stepperHover = Color.white.opacity(0.11)
        static let stepperPressed = Color.white.opacity(0.18)
        static let buttonHover = Color.white.opacity(0.12)
        static let switchOff = Color.white.opacity(0.16)
        static let tooltip = Color(hex: 0x26262A).opacity(0.97)
        static let glow = Color(hex: 0xC8CCD6)

        /// Stronger when Increase Contrast is on in System Settings.
        private static func white(_ opacity: Double, increasedContrast: Double) -> Color {
            Color(nsColor: NSColor(name: nil) { appearance in
                let isIncreased = appearance.bestMatch(from: [.darkAqua, .accessibilityHighContrastDarkAqua])
                    == .accessibilityHighContrastDarkAqua
                return NSColor(white: 1, alpha: isIncreased ? increasedContrast : opacity)
            })
        }
    }

    enum Fonts {
        static let temperatureSize: CGFloat = 44
        static let unitSize: CGFloat = 16
        static let labelSize: CGFloat = 12
        static let smallSize: CGFloat = 11

        static let temperature = Font.system(size: temperatureSize, weight: .semibold).monospacedDigit()
        static let unit = Font.system(size: unitSize, weight: .medium)
        static let room = Font.system(size: 13, weight: .medium)
        static let roomValue = Font.system(size: 13, weight: .bold)
        static let section = Font.system(size: smallSize, weight: .medium)
        static let tile = Font.system(size: labelSize, weight: .semibold)
        static let small = Font.system(size: smallSize, weight: .semibold)
        static let status = Font.system(size: 12)
        static let helpTag = Font.system(size: smallSize, weight: .medium)
        static let button = Font.system(size: labelSize, weight: .medium)
        static let rowLabel = Font.system(size: 13, weight: .medium)
        static let rowDetail = Font.system(size: smallSize)
        static let deviceName = Font.system(size: 15, weight: .semibold)
    }

    enum Radius {
        static let small: CGFloat = 6
        static let button: CGFloat = 7
        static let medium: CGFloat = 8
        static let large: CGFloat = 10
        static let settingsCard: CGFloat = 12
        static let tile: CGFloat = 14
        static let card: CGFloat = 16
        static let popover: CGFloat = 18
    }

    enum Size {
        static let popoverWidth: CGFloat = 340
        static let popoverInset: CGFloat = 17  // 16 of padding inside the border
        static let modelWidth: CGFloat = 306
        static let modelHeight: CGFloat = 250
        static let round: CGFloat = 44
        static let temperatureCard: CGFloat = 70
        static let tileHeight: CGFloat = 70.5
        static let chipHeight: CGFloat = 38
        static let segmentHeight: CGFloat = 32
        static let sectionLabel: CGFloat = 14
        static let gearButton: CGFloat = 32
        static let gearOutset: CGFloat = 6
    }

    enum Space {
        static let sections: CGFloat = 14
        static let settings: CGFloat = 16
        static let label: CGFloat = 6
        static let grid: CGFloat = 8
        static let segments: CGFloat = 2
        static let tileContent: CGFloat = 9
        static let footerTop: CGFloat = 10
    }

    enum Opacity {
        static func off(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.7 : 0.5 }
        static func locked(_ contrast: ColorSchemeContrast) -> Double { contrast == .increased ? 0.45 : 0.3 }
        static let disabledGlyph = 0.35
        static let grain = 0.08
    }

    enum Motion {
        static let press = easeOut(0.08)
        static let stepperPress = easeOut(0.09)
        static let stepperFill = ease(0.12)
        static let stepperGlyph = ease(0.2)
        static let helpTag = ease(0.12)
        static let lock = ease(0.2)
        static let digitOut = standard(0.24)
        static let digitIn = standard(0.28)
        static let digitCrossfade = Animation.linear(duration: 0.12)
        static let digitStagger = 0.04
        static let tileColor = ease(0.2)
        static let tileFillIn = standard(0.26)
        static let tileFadeIn = Animation.linear(duration: 0.08)
        static let tileFillOut = Animation.timingCurve(0.42, 0, 1, 1, duration: 0.15)
        static let tileFillReduced = ease(0.15)
        static let fanPill = standard(0.24)
        static let fanLabel = ease(0.2).delay(0.04)
        static let chip = ease(0.18)
        static let switchTrack = ease(0.2)
        static let switchKnob = standard(0.22)
        static let segment = ease(0.18)
        static let pane = easeOut(0.18)
        static let statusDot = ease(0.2)

        static let helpTagDelay = Duration.milliseconds(500)
        static let holdDelay = Duration.milliseconds(420)

        /// The wait after the nth repeat while a temperature button is held.
        static func holdInterval(_ n: Int) -> Duration { .milliseconds(max(55, 160 - 12 * n)) }

        nonisolated static let standardCurve = UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0.2, y: 0.8), endControlPoint: UnitPoint(x: 0.2, y: 1)
        )
        nonisolated static let easeOutCurve = UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0, y: 0), endControlPoint: UnitPoint(x: 0.58, y: 1)
        )
        nonisolated static let fanSpinCurve = UnitCurve.bezier(
            startControlPoint: UnitPoint(x: 0.15, y: 0.7), endControlPoint: UnitPoint(x: 0.3, y: 1)
        )

        private static func standard(_ duration: Double) -> Animation {
            .timingCurve(0.2, 0.8, 0.2, 1, duration: duration)
        }
        private static func ease(_ duration: Double) -> Animation {
            .timingCurve(0.25, 0.1, 0.25, 1, duration: duration)
        }
        private static func easeOut(_ duration: Double) -> Animation {
            .timingCurve(0, 0, 0.58, 1, duration: duration)
        }
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB, red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255
        )
    }
}
