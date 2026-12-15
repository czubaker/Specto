import Foundation

// MARK: - YouTubeTabPages

/// The pages left open on YouTube's tabs, so a tab comes back as it was left (ADR-0082).
///
/// YouTube's tabs share one navigation path (`YouTubeViewModelStore.navigationPath`), the one
/// of the tab on screen. Leaving a tab keeps its path here; coming back takes it. A click on
/// the tab already open still goes to its first page.
///
/// A video's page takes the player when it comes up: it starts its video, or pulls the one
/// playing out of the player bar into itself. A stack rebuilt with its path brings its
/// covered pages up too, so only one video page ever comes back: the page on top, while its
/// video is still the one playing. Coming back then puts the video in its page again. A tab
/// left on a video that has since stopped, or given way to another, comes back on the page
/// under it, and a video page under another page is left out: a tab never starts a video by
/// itself, and never takes one into a page that is out of sight.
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
        var pages = path.filter { $0.watchVideoId == nil }
        if let top = path.last, let videoID = top.watchVideoId, videoID == playingVideoID {
            pages.append(top)
        }
        return pages
    }

    /// Forgets every tab's pages: another account's pages are not this one's.
    mutating func removeAll() {
        self.paths.removeAll()
    }
}
