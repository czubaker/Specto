import Foundation
import Observation
import SwiftUI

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
