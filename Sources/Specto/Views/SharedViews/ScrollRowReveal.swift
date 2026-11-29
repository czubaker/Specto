import SwiftUI

// MARK: - ScrollRowReveal

/// How many rows of a long list are built so far, for a list that shares a
/// scroll view with other columns.
///
/// A lazy stack is only lazy as the scroll view's own content. Beside another
/// column (the watch page's comments next to its related videos) it builds
/// rows far below the window, and every one of them is laid out again on each
/// frame of a window resize or a sidebar animation. Such a list shows its
/// first rows and adds more as scrolling nears their end.
struct ScrollRowReveal: Equatable {
    private(set) var count: Int
    let step: Int

    init(initial: Int, step: Int) {
        self.count = initial
        self.step = step
    }

    /// Builds the next rows, if `total` has more.
    mutating func revealMore(of total: Int) {
        guard self.count < total else { return }
        self.count = min(total, self.count + self.step)
    }
}

extension View {
    /// Builds more of the list's rows as scrolling nears the end of the ones
    /// it has. Apply to the stack holding the rows.
    func revealsRowsOnScroll(_ reveal: Binding<ScrollRowReveal>, of total: Int) -> some View {
        self.overlay(alignment: .bottom) {
            if reveal.wrappedValue.count < total {
                // On screen once scrolling comes within its height of the last
                // row, so the next rows are there before the list's end is.
                // A new one each time, so it reports again if the rows it
                // added still leave it on screen.
                Color.clear
                    .frame(height: ScrollRowRevealMetrics.leadDistance)
                    .onScrollVisibilityChange(threshold: 0.01) { isVisible in
                        if isVisible {
                            reveal.wrappedValue.revealMore(of: total)
                        }
                    }
                    .id(reveal.wrappedValue.count)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
    }
}

// MARK: - ScrollRowRevealMetrics

enum ScrollRowRevealMetrics {
    /// How far before the last built row the next ones are added.
    static let leadDistance: CGFloat = 400
}
