import AppKit
import SwiftUI

/// Measures text from the top of its capitals to its baseline.
///
/// This way labels look centered, as in the design. Normally the space above the capitals and below
/// the baseline counts too, and those two differ.
private struct CapHeight: Layout {
    /// The size of the text's font, which must be the system font.
    let fontSize: CGFloat

    /// How tall the capitals are.
    private var height: CGFloat { NSFont.systemFont(ofSize: fontSize).capHeight }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        CGSize(width: subviews[0].sizeThatFits(proposal).width, height: height)
    }

    // Put the text's baseline on the bottom edge.
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let baseline = subviews[0].dimensions(in: proposal)[VerticalAlignment.firstTextBaseline]
        subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.maxY - baseline), proposal: proposal)
    }
}

extension View {
    /// Measures text only from the top of its capitals to its baseline.
    ///
    /// - Parameter fontSize: The size of the text's font.
    /// - Returns: The text in a smaller frame. Letters such as g reach out of it.
    func trimmedToCapitals(fontSize: CGFloat) -> some View {
        CapHeight(fontSize: fontSize) { self }
    }

    /// Puts a filled shape behind the view, with a border of 1 point inside its edge.
    ///
    /// - Parameters:
    ///   - fill: The color of the shape.
    ///   - border: The color of the border.
    ///   - radius: How round the corners are.
    /// - Returns: The view with the shape behind it.
    func surface(_ fill: Color, border: Color, radius: CGFloat) -> some View {
        background(fill, in: .rect(cornerRadius: radius, style: .circular))
            .overlay { RoundedRectangle(cornerRadius: radius, style: .circular).strokeBorder(border) }
    }
}
