import Foundation
import Observation

/// View model for a YouTube channel page: its header and Home videos, then
/// each tab the user opens (Videos, Shorts, Live, Playlists), page by page and
/// in the sort they pick.
@MainActor
@Observable
final class YouTubeChannelViewModel {
    /// Current loading state.
    private(set) var loadingState: LoadingState = .idle

    /// Loaded channel detail.
    private(set) var detail: YouTubeChannelDetail?

    /// Successful loads of the page, so the view can read the subscription
    /// again after a refresh.
    private(set) var loadCount = 0

    /// The tab on screen; Home until another is picked.
    private(set) var selectedTab: YouTubeChannelTab?

    /// Each opened tab's loaded items, by the tab's params. Kept while the
    /// user switches tabs, so going back doesn't load again.
    private(set) var tabPages: [String: YouTubeChannelTabPage] = [:]

    /// Tabs with a first page or a sort loading.
    private(set) var loadingTabs: Set<String> = []

    /// Tabs whose first page failed.
    private(set) var tabErrors: [String: LoadingError] = [:]

    /// Tabs whose next page failed; they wait for Try Again.
    private(set) var loadMoreFailedTabs: Set<String> = []

    /// The About panel, once opened.
    private(set) var about: YouTubeChannelAbout?
    private(set) var isLoadingAbout = false
    private(set) var aboutError: LoadingError?

    /// What a watch page said about the account's subscription, and the
    /// subscription change it was read after.
    private struct LoadedSubscription {
        let isSubscribed: Bool
        var notificationPreference: ChannelNotificationPreference?
        let changeCount: Int
    }

    private var loadedSubscription: LoadedSubscription?

    let channelId: String
    /// Invalidates stale in-flight loads when a newer one starts
    /// (SwiftUI restarts .task during launch/layout churn; latest wins).
    private var loadGeneration = 0
    /// Per tab: bumped by a reload or a sort, so older pages are dropped.
    private var tabGenerations: [String: Int] = [:]
    /// Tabs with a next page loading, so the sentinel asks once.
    private var loadingMoreTabs: Set<String> = []

    let client: any YouTubeClientProtocol
    private let logger = DiagnosticsLogger.api

    init(channelId: String, client: any YouTubeClientProtocol) {
        self.channelId = channelId
        self.client = client
    }

    func load() async {
        self.loadGeneration += 1
        let generation = self.loadGeneration
        self.loadingState = .loading
        do {
            let detail = try await self.client.getChannel(channelId: self.channelId)
            guard generation == self.loadGeneration else { return }
            if self.detail?.header.aboutContinuation != detail.header.aboutContinuation {
                self.about = nil
                self.aboutError = nil
            }
            self.detail = detail
            self.loadCount += 1
            self.loadingState = .loaded
        } catch {
            guard generation == self.loadGeneration else { return }
            // A cancelled load (view went away mid-flight) is not an
            // error; reset so the next task run reloads.
            if error is CancellationError {
                self.loadingState = .idle
                return
            }
            self.logger.error("Failed to load YouTube channel: \(error.localizedDescription)")
            self.loadingState = .error(LoadingError(from: error))
        }
    }

    /// Reloads the header and Home, and the tab on screen from its first page.
    func refresh() async {
        // The tab on screen keeps its page until the new one arrives, so a
        // refresh cut short doesn't leave it empty.
        var kept: [String: YouTubeChannelTabPage] = [:]
        if let tab = self.selectedTab, let page = self.tabPages[tab.params] {
            kept[tab.params] = page
        }
        self.tabPages = kept
        self.tabErrors = [:]
        self.loadMoreFailedTabs = []
        await self.load()
        if let tab = self.selectedTab, tab.kind != .home {
            await self.loadTab(tab)
        }
    }

    // MARK: Tabs

    /// Shows `tab`, loading its first page the first time.
    func select(_ tab: YouTubeChannelTab) async {
        self.selectedTab = tab
        guard tab.kind != .home, self.tabPages[tab.params] == nil, !self.loadingTabs.contains(tab.params) else {
            return
        }
        await self.loadTab(tab)
    }

    func page(for tab: YouTubeChannelTab) -> YouTubeChannelTabPage? {
        self.tabPages[tab.params]
    }

    /// Whether the tab on screen's next page failed.
    var hasLoadMoreFailed: Bool {
        self.selectedTab.map { self.loadMoreFailedTabs.contains($0.params) } ?? false
    }

    /// Asks for the tab on screen's next page again after a failure.
    func retryLoadMore() async {
        guard let tab = self.selectedTab else { return }
        self.loadMoreFailedTabs.remove(tab.params)
        await self.loadMore()
    }

    /// Loads the next page of the tab on screen, once per token.
    func loadMore() async {
        guard let tab = self.selectedTab,
              let token = self.tabPages[tab.params]?.continuation,
              !self.loadingMoreTabs.contains(tab.params),
              !self.loadMoreFailedTabs.contains(tab.params)
        else { return }
        let key = tab.params
        let generation = self.tabGenerations[key, default: 0]
        self.loadingMoreTabs.insert(key)
        defer { self.loadingMoreTabs.remove(key) }
        do {
            let next = try await self.client.getChannelTabContinuation(token)
            guard generation == self.tabGenerations[key, default: 0], var page = self.tabPages[key] else { return }
            page.videos = YouTubeFeedParser.deduplicate(page.videos + next.videos)
            page.shorts = YouTubeFeedParser.deduplicate(page.shorts + next.shorts)
            var seen = Set(page.playlists.map(\.playlistId))
            page.playlists += next.playlists.filter { seen.insert($0.playlistId).inserted }
            page.continuation = next.continuation
            self.tabPages[key] = page
        } catch {
            guard !(error is CancellationError), generation == self.tabGenerations[key, default: 0] else { return }
            self.logger.error("Failed to load more of a YouTube channel tab: \(error.localizedDescription)")
            self.loadMoreFailedTabs.insert(key)
        }
    }

    /// Reloads the tab on screen in another sort (Latest, Popular, Oldest).
    func selectSort(_ option: YouTubeChannelSortOption) async {
        guard let tab = self.selectedTab, let token = option.continuation, !option.isSelected else { return }
        let key = tab.params
        let generation = self.bumpGeneration(for: key)
        self.loadingTabs.insert(key)
        self.loadMoreFailedTabs.remove(key)
        defer {
            if generation == self.tabGenerations[key, default: 0] {
                self.loadingTabs.remove(key)
            }
        }
        do {
            var page = try await self.client.getChannelTabContinuation(token)
            guard generation == self.tabGenerations[key, default: 0] else { return }
            // The reload brings the sort chips with the new selection; keep
            // the old ones, marked, if it didn't.
            if page.sortOptions.isEmpty {
                page.sortOptions = (self.tabPages[key]?.sortOptions ?? []).map {
                    YouTubeChannelSortOption(title: $0.title, continuation: $0.continuation, isSelected: $0.title == option.title)
                }
            }
            self.tabPages[key] = page
        } catch {
            guard !(error is CancellationError) else { return }
            self.logger.error("Failed to sort a YouTube channel tab: \(error.localizedDescription)")
        }
    }

    private func loadTab(_ tab: YouTubeChannelTab) async {
        let key = tab.params
        let generation = self.bumpGeneration(for: key)
        self.loadingTabs.insert(key)
        self.tabErrors[key] = nil
        self.loadMoreFailedTabs.remove(key)
        defer {
            if generation == self.tabGenerations[key, default: 0] {
                self.loadingTabs.remove(key)
            }
        }
        do {
            let page = try await self.client.getChannelTab(channelId: self.channelId, params: tab.params)
            guard generation == self.tabGenerations[key, default: 0] else { return }
            self.tabPages[key] = page
        } catch {
            guard generation == self.tabGenerations[key, default: 0], !(error is CancellationError) else { return }
            self.logger.error("Failed to load a YouTube channel tab: \(error.localizedDescription)")
            self.tabErrors[key] = LoadingError(from: error)
        }
    }

    // MARK: About

    /// Loads the About panel (the whole description, links, stats) once.
    func loadAbout() async {
        guard self.about == nil, !self.isLoadingAbout,
              let token = self.detail?.header.aboutContinuation
        else { return }
        self.isLoadingAbout = true
        self.aboutError = nil
        defer { self.isLoadingAbout = false }
        do {
            self.about = try await self.client.getChannelAbout(continuation: token)
        } catch {
            guard !(error is CancellationError) else { return }
            self.logger.error("Failed to load a YouTube channel's About panel: \(error.localizedDescription)")
            self.aboutError = LoadingError(from: error)
        }
    }

    // MARK: Subscription

    /// Whether the account follows the channel, shared with every other
    /// Subscribe button for it; nil until a page has said.
    var isSubscribed: Bool? {
        YouTubeChannelSubscriptions.shared.isSubscribed(to: self.channelId) ?? self.loadedSubscription?.isSubscribed
    }

    /// The notification bell, while the subscription is the one it was loaded
    /// for: after unsubscribing and subscribing again YouTube starts the
    /// channel at its default level, which `loadSubscription()` reads again.
    var notificationPreference: ChannelNotificationPreference? {
        guard self.isSubscribed == true, let loadedSubscription,
              YouTubeChannelSubscriptions.shared.changeCounts[self.channelId, default: 0] == loadedSubscription.changeCount
        else { return nil }
        return loadedSubscription.notificationPreference
    }

    /// Reads whether the account follows the channel, and its bell, from the
    /// watch page of one of the channel's own videos: a channel page's header
    /// carries no bell, and watch-next's `subscribeButtonRenderer` is the
    /// shape the watch page already reads. Call it again after a
    /// subscription change to pick up the bell YouTube starts the channel at.
    func loadSubscription() async {
        let changeCount = YouTubeChannelSubscriptions.shared.changeCounts[self.channelId, default: 0]
        for videoId in await self.ownVideoCandidates() {
            guard !Task.isCancelled else { return }
            do {
                let data = try await self.client.getWatchNext(videoId: videoId)
                guard data.channel?.channelId == self.channelId, let isSubscribed = data.isSubscribed else { continue }
                guard changeCount == YouTubeChannelSubscriptions.shared.changeCounts[self.channelId, default: 0] else {
                    return
                }
                YouTubeChannelSubscriptions.shared.seed(isSubscribed, channelId: self.channelId)
                self.loadedSubscription = LoadedSubscription(
                    isSubscribed: isSubscribed,
                    notificationPreference: data.notificationPreference,
                    changeCount: changeCount
                )
                return
            } catch {
                guard !(error is CancellationError) else { return }
                self.logger.error("Failed to read a YouTube channel's subscription: \(error.localizedDescription)")
                return
            }
        }
    }

    /// Subscribes or unsubscribes, through the state the watch page and the
    /// player bar share. The page calls `loadSubscription()` after every
    /// change, wherever it was made, to pick up the bell YouTube set.
    func setSubscribed(_ subscribed: Bool) async {
        await YouTubeChannelSubscriptions.shared.setSubscribed(
            subscribed,
            channelId: self.channelId,
            client: self.client
        )
    }

    /// Picks a notification bell option: shown at once, rolled back if
    /// YouTube refuses it.
    func setNotificationPreference(_ option: ChannelNotificationPreference.Option) async {
        guard let loaded = self.loadedSubscription, let previous = loaded.notificationPreference,
              previous.current?.id != option.id
        else { return }
        self.loadedSubscription?.notificationPreference = previous.selecting(option)
        do {
            try await self.client.modifyNotificationPreference(params: option.params)
        } catch {
            if self.loadedSubscription?.notificationPreference == previous.selecting(option) {
                self.loadedSubscription?.notificationPreference = previous
            }
            self.logger.error("Failed to change a channel's notification preference: \(error.localizedDescription)")
        }
    }

    /// Up to three of the channel's own videos or Shorts to read the
    /// subscription from: the landing tab's, else the Videos or Shorts tab's
    /// first page (kept, so opening that tab doesn't load it again).
    private func ownVideoCandidates() async -> [String] {
        func own(_ videos: [YouTubeVideo]) -> [String] {
            videos.filter { $0.channelId == nil || $0.channelId == self.channelId }.prefix(3).map(\.videoId)
        }
        guard let detail = self.detail else { return [] }
        var candidates = own(detail.videos)
        for page in self.tabPages.values where candidates.isEmpty {
            candidates = own(page.videos + page.shorts)
        }
        if candidates.isEmpty,
           let tab = detail.tabs.first(where: { $0.kind == .videos }) ?? detail.tabs.first(where: { $0.kind == .shorts }),
           let page = try? await self.client.getChannelTab(channelId: self.channelId, params: tab.params)
        {
            if self.tabPages[tab.params] == nil {
                self.tabPages[tab.params] = page
            }
            candidates = own(page.videos + page.shorts)
        }
        return candidates
    }

    private func bumpGeneration(for key: String) -> Int {
        let generation = self.tabGenerations[key, default: 0] + 1
        self.tabGenerations[key] = generation
        return generation
    }
}
