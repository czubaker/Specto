import Foundation

// MARK: - YouTubeTabPages

/// The pages left open on YouTube's tabs, so a tab comes back as it was left (ADR-0082).
///
/// YouTube's tabs share one navigation path (`YouTubeViewModelStore.navigationPath`), the one
/// of the tab on screen. Leaving a tab keeps its path here; coming back takes it. A click on
/// the tab already open still goes to its first page.
///
/// A video's page starts its video when it appears, so it is kept only while that video is
/// still the one playing: coming back then puts the video in its page again. A tab left on a
/// video that has since stopped, or given way to another, comes back on the page under it,
/// and never starts a video by itself.
///
/// Search is not a tab and keeps nothing: it opens on its field, and puts back the page it
/// covered when it closes (`NavigationHistory`).
struct YouTubeTabPages: Equatable {
    private var paths: [YouTubeNavigationItem: [YouTubeRoute]] = [:]

    /// Keeps `path` as the pages open on `tab`.
    mutating func remember(_ path: [YouTubeRoute], for tab: YouTubeNavigationItem) {
        guard tab != .search, !path.isEmpty else {
            self.paths[tab] = nil
            return
        }
        self.paths[tab] = path
    }

    /// The pages to show on coming back to `tab`, with `playingVideoID` the video playing now.
    func path(for tab: YouTubeNavigationItem, playingVideoID: String?) -> [YouTubeRoute] {
        guard tab != .search, let path = self.paths[tab] else { return [] }
        return path.filter { route in
            guard let videoID = route.watchVideoId else { return true }
            return videoID == playingVideoID
        }
    }

    /// Forgets every tab's pages: another account's pages are not this one's.
    mutating func removeAll() {
        self.paths.removeAll()
    }
}
