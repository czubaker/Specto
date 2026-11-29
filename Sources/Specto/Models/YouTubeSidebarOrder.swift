import Foundation

// MARK: - YouTubeSidebarSection

/// A section of the YouTube sidebar Specto had before its tabs (ADR-0052).
enum YouTubeSidebarSection: String, CaseIterable {
    case main
    case discover
    case collection

    /// The section's items in their standard order.
    var standardItems: [YouTubeNavigationItem] {
        switch self {
        case .main: [.search, .home, .subscriptions]
        case .discover: [.explore, .shorts]
        case .collection: [.likedVideos, .watchLater, .history, .playlists]
        }
    }
}

// MARK: - YouTubeSidebarOrder

/// The order the user gave the YouTube sidebar's items, read only to carry a
/// rearranged sidebar over to the tabs (`TabBarLayout.migrating`). Stored as
/// item IDs per section; an unknown ID is dropped, and an item the saved
/// order lacks goes to the end of its section.
struct YouTubeSidebarOrder: Codable, Equatable {
    private var orders: [String: [String]] = [:]

    static let standard = Self()

    func items(in section: YouTubeSidebarSection) -> [YouTubeNavigationItem] {
        let standard = section.standardItems
        let saved = (self.orders[section.rawValue] ?? []).compactMap { id in
            standard.first { $0.id == id }
        }
        var seen = Set<String>()
        return (saved + standard).filter { seen.insert($0.id).inserted }
    }

    /// Every item, section after section.
    var allItems: [YouTubeNavigationItem] {
        YouTubeSidebarSection.allCases.flatMap { self.items(in: $0) }
    }
}
