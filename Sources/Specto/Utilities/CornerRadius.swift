import SwiftUI

// MARK: - CornerRadius

/// Specto's corner radius scale. Every rounded rectangle picks one of these
/// steps and draws continuous corners (``SwiftUI/Shape/rounded(_:)``), so
/// shapes across the app read as one family, as on iOS 26 and macOS 26.
///
/// | Step | Radius | Used for |
/// |------|--------|----------|
/// | ``badge`` | 4 | The explicit badge, skeleton text lines |
/// | ``small`` | 6 | Small artwork up to about 56 pt: song, queue, search and notification thumbnails |
/// | ``medium`` | 12 | Video thumbnails and card artwork up to about 200 pt, song row highlights, menu-like dropdowns, wells inside a panel |
/// | ``large`` | 16 | Cards with an inset around their artwork, in-page panels, video row highlights, the watch page video, artwork of 200 pt or more |
/// | ``panel`` | 20 | Floating glass panels (queue, lyrics) and toasts |
///
/// A shape nested inside another with an inset takes
/// ``concentric(_:inset:)`` so the two curves stay parallel: a duration
/// badge sits 6 pt inside a ``medium`` thumbnail, so it is 12 − 6 = 6; a
/// chapter card (``large``) pads its thumbnail by 8 pt, so the thumbnail is 8;
/// a video row's highlight sits 4 pt outside its ``medium`` thumbnail, so the
/// highlight is 12 + 4 = ``large``. The radii are computed rather than left
/// to `ConcentricRectangle`, which needs macOS 26, so macOS 15 draws the same
/// shapes.
///
/// Circles and capsules stay circles and capsules. The Spotlight-style prompt
/// panels (command bar, Ask) keep their 26 pt corners around a 20 pt field
/// (ADR-0051).
enum CornerRadius {
    static let badge: CGFloat = 4
    static let small: CGFloat = 6
    static let medium: CGFloat = 12
    static let large: CGFloat = 16
    static let panel: CGFloat = 20

    /// The radius of a shape inset by `inset` inside a shape of radius
    /// `outer`, so the two corners are concentric.
    static func concentric(_ outer: CGFloat, inset: CGFloat) -> CGFloat {
        max(outer - inset, 0)
    }

    /// How far a video row's hover highlight reaches past its thumbnail:
    /// ``medium`` + 4 = ``large``, the highlight's radius.
    static let videoRowHighlightInset: CGFloat = 4
}

extension Shape where Self == RoundedRectangle {
    /// A rounded rectangle with continuous corners, normally at a
    /// ``CornerRadius`` step.
    static func rounded(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }
}
