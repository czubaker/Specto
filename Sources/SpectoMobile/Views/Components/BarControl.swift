import SwiftUI

// MARK: - BarControl

/// What the app draws itself in a tab's navigation bar: the switch between YouTube and YouTube
/// Music, the bell and the account picture.
///
/// The bar's own glass is as high as the bar decides and as wide as the label needs with room
/// at the sides, so a round picture left to it came out an oval, and one drawn apart from it
/// came out a different size from the button beside it. These three are drawn here, each on
/// glass of the one height below, so they cannot differ.
enum BarControl {
    /// The height of each, and the width of the round ones: a bar button's 44 points.
    static let height: CGFloat = 44
}

extension View {
    /// Glass of a bar control's height behind this view: a circle of that width for a symbol or
    /// a picture, a capsule as wide as it needs for a label.
    func barControlGlass(isRound: Bool) -> some View {
        self.modifier(BarControlGlass(isRound: isRound))
    }
}

// MARK: - BarControlGlass

private struct BarControlGlass: ViewModifier {
    let isRound: Bool

    func body(content: Content) -> some View {
        if self.isRound {
            content
                .frame(width: BarControl.height, height: BarControl.height)
                .glassEffect(.regular.interactive(), in: .circle)
                .contentShape(.circle)
        } else {
            content
                .padding(.horizontal, 14)
                .frame(height: BarControl.height)
                .glassEffect(.regular.interactive(), in: .capsule)
                .contentShape(.capsule)
        }
    }
}
