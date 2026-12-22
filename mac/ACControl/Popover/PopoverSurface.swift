import SwiftUI

/// Black, with a silver glow from the bottom while the AC is on, and a little film grain.
struct PopoverSurface: View {
    let isOn: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Theme.Radius.popover, style: .circular)
        ZStack {
            Theme.Colors.surface
            if isOn { glow }
            Image(.grain)
                .resizable(resizingMode: .tile)
                .opacity(Theme.Opacity.grain)
                .blendMode(.screen)
        }
        .compositingGroup()
        .clipShape(shape)
        .overlay { shape.strokeBorder(isOn ? Theme.Colors.borderStrong : Theme.Colors.borderSubtle) }
        .accessibilityHidden(true)
    }

    /// An ellipse around the middle of the bottom edge, 150% as wide and 70% as tall as the panel.
    private var glow: some View {
        GeometryReader { panel in
            EllipticalGradient(stops: [
                .init(color: Theme.Colors.glow.opacity(0.42), location: 0),
                .init(color: Theme.Colors.glow.opacity(0.12), location: 0.42),
                .init(color: Theme.Colors.glow.opacity(0), location: 0.74),
            ])
            .frame(width: panel.size.width * 3, height: panel.size.height * 1.4)
            .position(x: panel.size.width / 2, y: panel.size.height)
        }
    }
}
