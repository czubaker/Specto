import SwiftUI

// MARK: - SkeletonView

/// A skeleton loading placeholder with shimmer animation.
/// Use this to indicate content is loading while maintaining layout structure.
/// The shimmer is a `ShimmerSweep`, drawn by the render server: a page of
/// placeholders animating in SwiftUI kept the main thread busy on every
/// display refresh for as long as the page loaded.
struct SkeletonView: View {
    /// The shape of the skeleton element.
    enum Shape {
        case rectangle(cornerRadius: CGFloat)
        case circle
        case capsule
    }

    let shape: Shape

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let animationDuration: TimeInterval = 1.5

    var body: some View {
        switch self.shape {
        case let .rectangle(cornerRadius):
            self.placeholder(in: .rounded(cornerRadius))
        case .circle:
            self.placeholder(in: Circle())
        case .capsule:
            self.placeholder(in: Capsule())
        }
    }

    private func placeholder(in shape: some SwiftUI.Shape) -> some View {
        shape
            .fill(.quaternary)
            .overlay {
                if self.reduceMotion {
                    Color.primary.opacity(0.1)
                } else {
                    // A band as wide as the shape, dimmer at its edges, that
                    // enters from one width before the shape and leaves two
                    // widths on.
                    ShimmerSweep(
                        opacities: [0.08, 0.18, 0.08],
                        bandFraction: 1,
                        leadIn: 1,
                        leadOut: 1,
                        duration: Self.animationDuration
                    )
                }
            }
            .clipShape(shape)
    }
}

// MARK: - Convenience Initializers

extension SkeletonView {
    /// Rectangle skeleton with optional corner radius.
    static func rectangle(cornerRadius: CGFloat = CornerRadius.medium) -> SkeletonView {
        SkeletonView(shape: .rectangle(cornerRadius: cornerRadius))
    }

    /// Circle skeleton for avatars/thumbnails.
    static var circle: SkeletonView {
        SkeletonView(shape: .circle)
    }

    /// Capsule skeleton for tags/chips.
    static var capsule: SkeletonView {
        SkeletonView(shape: .capsule)
    }
}

// MARK: - SkeletonCardView

/// A skeleton placeholder for card layouts (thumbnail + text).
struct SkeletonCardView: View {
    let width: CGFloat
    let height: CGFloat

    init(width: CGFloat = 160, height: CGFloat = 160) {
        self.width = width
        self.height = height
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Thumbnail skeleton
            SkeletonView.rectangle(cornerRadius: CornerRadius.medium)
                .frame(width: self.width, height: self.height)

            // Title skeleton
            SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                .frame(width: self.width * 0.8, height: 14)

            // Subtitle skeleton
            SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                .frame(width: self.width * 0.5, height: 12)
        }
    }
}

// MARK: - SkeletonRowView

/// A skeleton placeholder for list rows.
struct SkeletonRowView: View {
    var showThumbnail: Bool = true
    var thumbnailSize: CGFloat = 48

    var body: some View {
        HStack(spacing: 12) {
            if self.showThumbnail {
                SkeletonView.rectangle(cornerRadius: CornerRadius.small)
                    .frame(width: self.thumbnailSize, height: self.thumbnailSize)
            }

            VStack(alignment: .leading, spacing: 6) {
                SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                    .frame(height: 14)

                SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                    .frame(width: 120, height: 12)
            }

            Spacer()

            SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                .frame(width: 45, height: 12)
        }
        .padding(.vertical, 8)
        .padding(.horizontal, DetailContentLayout.horizontalInset)
    }
}

// MARK: - SkeletonSectionView

/// A skeleton placeholder for a horizontal section (like home sections).
struct SkeletonSectionView: View {
    let cardCount: Int
    let cardWidth: CGFloat
    let cardHeight: CGFloat

    init(cardCount: Int = 5, cardWidth: CGFloat = 160, cardHeight: CGFloat = 160) {
        self.cardCount = cardCount
        self.cardWidth = cardWidth
        self.cardHeight = cardHeight
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            // Section title skeleton
            SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                .frame(width: 150, height: 20)

            // Cards
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 16) {
                    ForEach(0 ..< self.cardCount, id: \.self) { _ in
                        SkeletonCardView(width: self.cardWidth, height: self.cardHeight)
                    }
                }
            }
        }
    }
}

// MARK: - Preview

#Preview {
    VStack(spacing: 32) {
        // Individual skeletons
        HStack(spacing: 16) {
            SkeletonView.rectangle()
                .frame(width: 100, height: 100)

            SkeletonView.circle
                .frame(width: 60, height: 60)

            SkeletonView.capsule
                .frame(width: 80, height: 30)
        }

        // Card skeleton
        SkeletonCardView()

        // Row skeleton
        SkeletonRowView()
            .frame(maxWidth: 400)

        // Section skeleton
        SkeletonSectionView(cardCount: 3)
    }
    .padding()
    .frame(width: 600)
}
