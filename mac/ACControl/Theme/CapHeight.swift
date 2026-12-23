import AppKit
import SwiftUI

/// Measures text from the top of its capitals to its baseline, so labels are
/// centered by eye, as in the design.
private struct CapHeight: Layout {
    let fontSize: CGFloat

    private var height: CGFloat { NSFont.systemFont(ofSize: fontSize).capHeight }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: subviews[0].sizeThatFits(proposal).width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let baseline = subviews[0].dimensions(in: proposal)[VerticalAlignment.firstTextBaseline]
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.maxY - baseline), proposal: proposal)
    }
}

extension View {
    func trimmedToCapitals(fontSize: CGFloat) -> some View {
        CapHeight(fontSize: fontSize) { self }
    }

    /// A filled shape with a 1 pt border inside its edge.
    func surface(_ fill: Color, border: Color, radius: CGFloat) -> some View {
        background(fill, in: .rect(cornerRadius: radius, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(border) }
    }
}
