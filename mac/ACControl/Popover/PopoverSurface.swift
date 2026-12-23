import SwiftUI

/// The popover's background.
///
/// It is black with a little film grain. While the AC is on, a silver glow comes up from the
/// bottom.
struct PopoverSurface: View {
    /// Whether to show the glow.
    let isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .circular)
        ZStack {
            Theme.Colors.surface
            if isOn { BottomGlow(inner: 0.42, middle: 0.12) }
            Grain()
        }
        // Blend the grain with the layers here, not with what is behind the popover.
        .compositingGroup()
        .clipShape(shape)
        .overlay { shape.strokeBorder(isOn ? Theme.Colors.borderStrong : Theme.Colors.borderSubtle) }
        .accessibilityHidden(true)
    }
}

/// Light from the middle of the bottom edge.
///
/// The design describes an ellipse 150% as wide and 70% as tall as the window. Those are the
/// distances from its center, so the view is twice that size.
struct BottomGlow: View {
    /// How strong the light is at the bottom edge, from 0 to 1.
    let inner: Double
    /// How strong it is a little under halfway out.
    let middle: Double
    /// How much of the window is above this view, such as the title bar.
    var extraHeight: CGFloat = 0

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

/// A fine film grain over the background.
struct Grain: View {
    var body: some View {
        Image(.grain)
            .resizable(resizingMode: .tile)
            .opacity(Theme.Opacity.grain)
            .blendMode(.screen)
    }
}
