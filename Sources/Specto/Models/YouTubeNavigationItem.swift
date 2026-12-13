import Foundation

// MARK: - YouTubeNavigationItem

/// The sections of the YouTube (video) experience: the toolbar's tabs, and
/// Search.
///
/// Mirrors the music side's `NavigationItem`, mapped to YouTube's content
/// model: the recommended feed, subscriptions, and the user's video library.
/// A playlist opens from the Playlists section, as a page pushed onto it.
enum YouTubeNavigationItem: Hashable, Identifiable, CaseIterable, Sendable {
    case home
    case search
    case subscriptions
    case explore
    case shorts
    case likedVideos
    case watchLater
    case playlists
    case history

    var id: String {
        switch self {
        case .home: "Home"
        case .search: "Search"
        case .subscriptions: "Subscriptions"
        case .explore: "Explore"
        case .shorts: "Shorts"
        case .likedVideos: "Liked Videos"
        case .watchLater: "Watch Later"
        case .playlists: "Playlists"
        case .history: "History"
        }
    }

    var displayName: String {
        switch self {
        case .home:
            String(localized: "Home")
        case .search:
            String(localized: "Search")
        case .subscriptions:
            String(localized: "Subscriptions")
        case .explore:
            String(localized: "Explore")
        case .shorts:
            String(localized: "Shorts")
        case .likedVideos:
            String(localized: "Liked Videos")
        case .watchLater:
            String(localized: "Watch Later")
        case .playlists:
            String(localized: "Playlists")
        case .history:
            String(localized: "History")
        }
    }

    var icon: String {
        switch self {
        case .home:
            "house"
        case .search:
            "magnifyingglass"
        case .subscriptions:
            "rectangle.stack.badge.play"
        case .explore:
            "globe"
        case .shorts:
            "rectangle.portrait.on.rectangle.portrait.angled"
        case .likedVideos:
            "hand.thumbsup.fill"
        case .watchLater:
            "clock"
        case .playlists:
            "list.and.film"
        case .history:
            "clock.arrow.circlepath"
        }
    }

    var requiresSignIn: Bool {
        switch self {
        case .home, .search, .explore, .shorts:
            false
        case .subscriptions, .likedVideos, .watchLater, .playlists, .history:
            true
        }
    }
}
