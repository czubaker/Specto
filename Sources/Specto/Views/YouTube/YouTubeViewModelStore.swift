import Foundation
import Observation
import SwiftUI

// MARK: - YouTubeViewModelStore

/// Owns the YouTube experience's view models so they persist across
/// source toggles and sidebar navigation (parallel to MainWindow's cached
/// music view models, but grouped to keep MainWindow lean).
@MainActor
@Observable
final class YouTubeViewModelStore {
    let client: any YouTubeClientProtocol

    /// Drill-in path for the active section's stack. Lives here (not in
    /// the content view) so toggling to Music and back restores the exact
    /// screen — e.g. the watch view you were on.
    var navigationPath: [YouTubeRoute] = [] {
        didSet {
            // A page that left the stack may never report it (see below).
            let videoIds = Set(self.navigationPath.compactMap(\.watchVideoId))
            self.watchPages.removeAll { !videoIds.contains($0.videoId) }
        }
    }

    /// The pages left open on the tabs that aren't on screen.
    @ObservationIgnored private(set) var tabPages = YouTubeTabPages()

    /// The tab whose pages `navigationPath` holds. A picked tab's stack is built a moment
    /// before `changeTab` hands it its pages; it reads none of the old tab's meanwhile
    /// (`path(for:)`). A video page built there, in the wrong stack, would take the playing
    /// video and give it up again as it goes: back into the pop-out window, or stopped.
    private(set) var pathTab: YouTubeNavigationItem = .home

    /// The pages for `tab`'s stack: the path while it is that tab's, else none.
    func path(for tab: YouTubeNavigationItem) -> [YouTubeRoute] {
        tab == self.pathTab ? self.navigationPath : []
    }

    /// What `tab`'s stack did to its pages (Back, a push). A stack whose tab no longer
    /// holds the path changes nothing.
    func setPath(_ path: [YouTubeRoute], for tab: YouTubeNavigationItem) {
        guard tab == self.pathTab else { return }
        self.navigationPath = path
    }

    /// The stack came up on `tab` with no tab change: at launch, or back from YouTube Music.
    /// The path stays as it is.
    func showsTab(_ tab: YouTubeNavigationItem) {
        guard self.pathTab != tab else { return }
        self.pathTab = tab
    }

    /// The tab changed: keeps the pages of the one left, and shows the ones kept for the one
    /// picked, or `restoredPath` where Search puts back the page it covered.
    func changeTab(
        from oldTab: YouTubeNavigationItem,
        to newTab: YouTubeNavigationItem,
        restoredPath: [YouTubeRoute]?,
        playingVideoID: String?
    ) {
        self.tabPages.remember(self.navigationPath, for: oldTab)
        self.navigationPath = restoredPath ?? self.tabPages.path(for: newTab, playingVideoID: playingVideoID)
        self.pathTab = newTab
        // Picking the Shorts tab, on its first page, is a hand that asks for a short.
        self.shortsArrivedByHand = newTab == .shorts && self.navigationPath.isEmpty
    }

    /// The Shorts tab was just picked on its first page (ADR-0084). Anything else that shows the
    /// Shorts page (a launch, Last Used, back from YouTube Music, another account, Back from a
    /// page kept on the tab) leaves the short standing still until a hand starts it.
    @ObservationIgnored private var shortsArrivedByHand = false

    /// Whether the Shorts page came because the tab was picked; asked once, as the page arrives.
    func takeShortsArrivalByHand() -> Bool {
        defer { self.shortsArrivedByHand = false }
        return self.shortsArrivedByHand
    }

    private(set) var home: YouTubeHomeViewModel
    private(set) var search: YouTubeSearchViewModel
    private(set) var explore: YouTubeExploreViewModel
    private(set) var shorts: YouTubeShortsViewModel
    private(set) var subscriptions: YouTubeSubscriptionsViewModel
    private(set) var history: YouTubeHistoryViewModel
    private(set) var playlists: YouTubePlaylistsViewModel
    private(set) var notifications: YouTubeNotificationsViewModel
    /// What the window reaches on a watch page: its Ask Gemini conversation
    /// (the toolbar's button beside Search; a page's own toolbar items would
    /// land after the account menu) and its lyrics (Find Lyrics in the
    /// account menu).
    struct WatchPage {
        let videoId: String
        let ask: YouTubeAskViewModel
        let lyrics: YouTubeLyricsViewModel
    }

    /// The watch pages in the stack, oldest first. A watch page that another
    /// page covers gets no `onDisappear`, so the window asks for the one on
    /// top of the path (`watchPageOnTop`) rather than trusting the last page
    /// to appear.
    private(set) var watchPages: [WatchPage] = []

    /// The watch page on top of the stack, if a watch page is on top.
    var watchPageOnTop: WatchPage? {
        guard let videoId = self.navigationPath.last?.watchVideoId else { return nil }
        return self.watchPages.last { $0.videoId == videoId }
    }

    func registerWatchPage(_ page: WatchPage) {
        guard !self.watchPages.contains(where: { $0.ask === page.ask }) else { return }
        self.watchPages.append(page)
    }

    func unregisterWatchPage(ask: YouTubeAskViewModel) {
        self.watchPages.removeAll { $0.ask === ask }
    }

    /// Home asks for no topic's row up front while it offers the categories as buttons, which
    /// ask for a category's videos when it is picked (`YouTubeHomeViewModel`).
    private static let homeLoadsTopicRailsUpFront: @MainActor () -> Bool = {
        !SettingsManager.shared.homeOffersCategoryButtons
    }

    init(client: any YouTubeClientProtocol) {
        self.client = client
        self.home = YouTubeHomeViewModel(client: client, loadsTopicRailsUpFront: Self.homeLoadsTopicRailsUpFront)
        self.search = YouTubeSearchViewModel(client: client)
        self.explore = YouTubeExploreViewModel(client: client)
        self.shorts = YouTubeShortsViewModel(client: client)
        self.subscriptions = YouTubeSubscriptionsViewModel(client: client)
        self.history = YouTubeHistoryViewModel(client: client)
        self.playlists = YouTubePlaylistsViewModel(client: client)
        self.notifications = YouTubeNotificationsViewModel(client: client)
    }

    /// Resets account-scoped state after an account switch.
    func resetForAccountChange() {
        self.navigationPath = []
        self.tabPages.removeAll()
        YouTubeChannelSubscriptions.shared.reset()
        YouTubeVideoActions.shared.invalidateMembership()
        // Cancel outgoing in-flight work before discarding the models: their
        // unstructured single-flight tasks intentionally survive SwiftUI task
        // cancellation, so account changes must explicitly stop them before the
        // shared client/cache scope moves to the new account.
        self.home.cancelLoad()
        self.search.cancelSearch()
        self.explore.cancelLoad()
        self.shorts.cancelLoad()
        self.subscriptions.cancelLoad()
        self.history.cancelLoad()
        self.playlists.cancelLoad()

        self.home = YouTubeHomeViewModel(client: self.client, loadsTopicRailsUpFront: Self.homeLoadsTopicRailsUpFront)
        self.search = YouTubeSearchViewModel(client: self.client)
        self.explore = YouTubeExploreViewModel(client: self.client)
        self.shorts = YouTubeShortsViewModel(client: self.client)
        self.subscriptions = YouTubeSubscriptionsViewModel(client: self.client)
        self.history = YouTubeHistoryViewModel(client: self.client)
        self.playlists = YouTubePlaylistsViewModel(client: self.client)
        self.notifications = YouTubeNotificationsViewModel(client: self.client)
    }

    /// Refreshes public guest-safe YouTube surfaces after sign-out.
    ///
    /// Signed-in-only surfaces (subscriptions, history, playlists) are reset
    /// above and hidden in guest mode, so only public feeds should fetch here.
    func refreshGuestContent() async {
        await self.home.refresh()
        await self.explore.refresh()
        await self.shorts.refresh()
    }
}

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
///
/// It lives in this file because the iPhone and iPad app compiles the store, file by file.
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
