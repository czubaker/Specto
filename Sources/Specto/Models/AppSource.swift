import Foundation

// MARK: - AppSource

/// The active content source for the app-wide experience.
///
/// Specto presents two parallel experiences over the same Google login:
/// YouTube Music (the default) and regular YouTube video. The toolbar's
/// button to the other source flips between them. Switching sources only
/// swaps the visible surface — playback from the other source continues.
enum AppSource: String, CaseIterable, Identifiable {
    /// The YouTube Music experience (default).
    case music

    /// The regular YouTube video experience.
    case video

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .music:
            String(localized: "Music")
        case .video:
            String(localized: "YouTube")
        }
    }

    /// The symbol that names this source: its Settings pane and its tile on
    /// the tour's welcome card. The control that switches between the two
    /// draws ``switchSymbol`` instead, whichever source is on screen.
    var icon: String {
        switch self {
        case .music:
            "music.note"
        case .video:
            "play.rectangle.fill"
        }
    }

    /// The symbol of the switch between YouTube Music and YouTube, the same
    /// from either side: one arrow left and one right, as the tour draws it.
    /// The Mac's and the iPad's toolbar button and the iPhone's top bar.
    static let switchSymbol = "arrow.left.arrow.right"
}

// MARK: - AppMode

/// Which experiences the app shows: both (the default, with the source
/// toggle), or only one of them, which the app then stays on. Ported in
/// spirit from KasetPlus's YouTube-only mode (github.com/Yoddikko/kasetPlus,
/// MIT), with a YouTube Music-only counterpart.
enum AppMode: String, CaseIterable, Identifiable {
    case both
    case youtubeOnly
    case musicOnly

    var id: String {
        rawValue
    }

    var displayName: String {
        switch self {
        case .both: String(localized: "YouTube and YouTube Music")
        case .youtubeOnly: String(localized: "YouTube Only")
        case .musicOnly: String(localized: "YouTube Music Only")
        }
    }

    /// The source the app stays on when it shows only one.
    var forcedSource: AppSource? {
        switch self {
        case .both: nil
        case .youtubeOnly: .video
        case .musicOnly: .music
        }
    }

    var showsMusic: Bool {
        self != .youtubeOnly
    }

    var showsYouTube: Bool {
        self != .musicOnly
    }
}
