import SwiftUI

/// Black, with a silver glow from the bottom while the AC is on, and a little film grain.
struct PopoverSurface: View {
    let isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .circular)
        ZStack {
            Theme.Colors.surface
            if isOn { BottomGlow(inner: 0.42, middle: 0.12) }
            Grain()
        }
        .compositingGroup()
        .clipShape(shape)
        .overlay { shape.strokeBorder(isOn ? Theme.Colors.borderStrong : Theme.Colors.borderSubtle) }
        .accessibilityHidden(true)
    }
}

/// An ellipse of light around the middle of the bottom edge, 150% as wide and 70% as tall as the window.
struct BottomGlow: View {
    let inner: Double
    let middle: Double
    var extraHeight: CGFloat = 0  // of the window, above this view

    var body: some View {
        GeometryReader { area in
            EllipticalGradient(stops: [
                .init(color: Theme.Colors.glow.opacity(inner), location: 0),
                .init(color: Theme.Colors.glow.opacity(middle), location: 0.42),
                .init(color: Theme.Colors.glow.opacity(0), location: 0.74),
            ])
            .frame(width: area.size.width * 3, height: (area.size.height + extraHeight) * 1.4)
            .position(x: area.size.width / 2, y: area.size.height)
        }
    }
}

struct Grain: View {
    var body: some View {
        Image(.grain)
            .resizable(resizingMode: .tile)
            .opacity(Theme.Opacity.grain)
            .blendMode(.screen)
    }
}
