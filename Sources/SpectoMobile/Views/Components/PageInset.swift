import SwiftUI

// MARK: - PageInset

/// How far a page's content stands from the window's sides: the Mac's inset
/// (`DetailContentLayout.horizontalInset`) in a window with the Mac's player bar, and the
/// iPhone's 16 points on the iPhone and in a narrow iPad window.
@MainActor
enum PageInset {
    /// The iPhone's, and a narrow window's.
    static let narrow: CGFloat = 16

    static var side: CGFloat {
        PlayerBarPlace.shared.hasPlayerBar ? DetailContentLayout.horizontalInset : self.narrow
    }
}

extension View {
    /// Insets a page's content from the window's sides by `PageInset.side`.
    func pageSideInset() -> some View {
        self.padding(.horizontal, PageInset.side)
    }
}
