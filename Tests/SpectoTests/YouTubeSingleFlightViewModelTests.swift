import Foundation
import Testing
@testable import Specto

// MARK: - YouTubeSingleFlightViewModelTests

@Suite("YouTube non-Home view model single-flight", .serialized, .tags(.viewModel), .timeLimit(.minutes(1)))
@MainActor
struct YouTubeSingleFlightViewModelTests {
    @Test("History concurrent loads coalesce and loaded load is a no-op")
    func historyLoadCoalescesAndNoOpsWhenLoaded() async {
        let client = SingleFlightYouTubeClient()
        client.historyFeed = YouTubeFeed(videos: MockYouTubeClient.makeVideos(count: 2), continuation: nil)
        let gate = AsyncGate()
        client.gate = gate
        let sut = YouTubeHistoryViewModel(client: client)

        let first = Task { await sut.load() }
        await self.waitUntil(client.historyCallCount == 1, "history request started")
        let second = Task { await sut.load() }
        await Task.yield()
        first.cancel()
        await Task.yield()

        #expect(client.historyCallCount == 1)
        await gate.open()
        await first.value
        await second.value

        #expect(sut.loadingState == .loaded)
        #expect(sut.videos.count == 2)
        await sut.load()
        #expect(client.historyCallCount == 1)

        client.gate = nil
        await sut.refresh()
        #expect(client.historyCallCount == 2)
    }

    @Test("Subscriptions concurrent loads coalesce feed and channel rail requests")
    func subscriptionsLoadCoalescesFeedAndChannels() async {
        let client = SingleFlightYouTubeClient()
        client.subscriptionsFeed = YouTubeFeed(videos: MockYouTubeClient.makeVideos(count: 3), continuation: nil)
        client.subscribedChannels = [YouTubeChannel(channelId: "UC1", name: "One")]
        let gate = AsyncGate()
        client.gate = gate
        let sut = YouTubeSubscriptionsViewModel(client: client)

        let first = Task { await sut.load() }
        await self.waitUntil(
            client.subscriptionsFeedCallCount == 1 && client.subscribedChannelsCallCount == 1,
            "subscriptions requests started"
        )
        let second = Task { await sut.load() }
        await Task.yield()
        first.cancel()
        await Task.yield()

        #expect(client.subscriptionsFeedCallCount == 1)
        #expect(client.subscribedChannelsCallCount == 1)
        await gate.open()
        await first.value
        await second.value

        #expect(sut.loadingState == .loaded)
        #expect(sut.videos.count == 3)
        #expect(sut.channels.count == 1)
        await sut.load()
        #expect(client.subscriptionsFeedCallCount == 1)
        #expect(client.subscribedChannelsCallCount == 1)

        client.gate = nil
        await sut.refresh()
        #expect(client.subscriptionsFeedCallCount == 2)
        #expect(client.subscribedChannelsCallCount == 2)
    }

    @Test("Shorts concurrent loads coalesce and refresh forces a reload")
    func shortsLoadCoalescesAndRefreshes() async {
        let client = SingleFlightYouTubeClient()
        client.shorts = MockYouTubeClient.makeVideos(count: 2)
        let gate = AsyncGate()
        client.gate = gate
        let sut = YouTubeShortsViewModel(client: client)

        let first = Task { await sut.load() }
        await self.waitUntil(client.shortsCallCount == 1, "Shorts request started")
        let second = Task { await sut.load() }
        await Task.yield()
        first.cancel()
        await Task.yield()

        #expect(client.shortsCallCount == 1)
        await gate.open()
        await first.value
        await second.value

        #expect(sut.loadingState == .loaded)
        #expect(sut.shorts.count == 2)
        await sut.load()
        #expect(client.shortsCallCount == 1)

        client.gate = nil
        await sut.refresh()
        #expect(client.shortsCallCount == 2)
    }

    @Test("Explore concurrent loads coalesce and loaded load is a no-op")
    func exploreLoadCoalescesAndNoOpsWhenLoaded() async {
        let client = SingleFlightYouTubeClient()
        client.destinationFeed = YouTubeFeed(videos: MockYouTubeClient.makeVideos(count: 2), continuation: nil)
        let gate = AsyncGate()
        client.gate = gate
        let sut = YouTubeExploreViewModel(client: client)
        sut.selectedDestination = .news

        let first = Task { await sut.load() }
        await self.waitUntil(client.destinationFeedCallCount == 1, "destination request started")
        let second = Task { await sut.load() }
        await Task.yield()
        first.cancel()
        await Task.yield()

        #expect(client.destinationFeedCallCount == 1)
        await gate.open()
        await first.value
        await second.value

        #expect(sut.loadingState == .loaded)
        #expect(sut.videos.count == 2)
        #expect(client.requestedDestinations == [.news])
        await sut.load()
        #expect(client.destinationFeedCallCount == 1)

        client.gate = nil
        await sut.refresh()
        #expect(client.destinationFeedCallCount == 2)
        #expect(client.requestedDestinations == [.news, .news])
    }

    @Test("Explore destination change cancels stale work and fetches the new selection")
    func exploreDestinationChangeStartsFreshLoad() async {
        let client = SingleFlightYouTubeClient()
        client.destinationFeed = YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "selected")], continuation: nil)
        let gate = AsyncGate()
        client.gate = gate
        let sut = YouTubeExploreViewModel(client: client)
        sut.selectedDestination = .news

        let stale = Task { await sut.load() }
        await self.waitUntil(client.destinationFeedCallCount == 1, "stale destination request started")

        sut.selectedDestination = .sports
        client.gate = nil
        await sut.load()
        #expect(client.destinationFeedCallCount == 2)
        #expect(client.requestedDestinations == [.news, .sports])
        #expect(sut.loadingState == .loaded)
        #expect(sut.videos.map(\.videoId) == ["selected"])

        await gate.open()
        await stale.value
        #expect(sut.loadingState == .loaded)
        #expect(sut.videos.map(\.videoId) == ["selected"])
    }

    @Test("Store account reset cancels and replaces account-scoped view models")
    func storeResetCancelsAndReplacesAccountScopedViewModels() async {
        let client = SingleFlightYouTubeClient()
        client.historyFeed = YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "new-account")], continuation: nil)
        let gate = AsyncGate()
        client.gate = gate
        let store = YouTubeViewModelStore(client: client)
        let oldHistory = store.history

        let staleLoad = Task { await oldHistory.load() }
        await self.waitUntil(client.historyCallCount == 1, "old history request started")

        store.resetForAccountChange()
        let newHistory = store.history

        #expect(ObjectIdentifier(oldHistory) != ObjectIdentifier(newHistory))

        client.gate = nil
        await newHistory.load()
        #expect(client.historyCallCount == 2)
        #expect(newHistory.loadingState == .loaded)
        #expect(newHistory.videos.map(\.videoId) == ["new-account"])

        await gate.open()
        await staleLoad.value
        #expect(newHistory.videos.map(\.videoId) == ["new-account"])
    }

    @Test("Playlists concurrent loads coalesce and refresh forces a reload")
    func playlistsLoadCoalescesAndRefreshes() async {
        let client = SingleFlightYouTubeClient()
        client.userPlaylists = [YouTubePlaylist(playlistId: "PL1", title: "One")]
        let gate = AsyncGate()
        client.gate = gate
        let sut = YouTubePlaylistsViewModel(client: client)

        let first = Task { await sut.load() }
        await self.waitUntil(client.userPlaylistsCallCount == 1, "playlists request started")
        let second = Task { await sut.load() }
        await Task.yield()
        first.cancel()
        await Task.yield()

        #expect(client.userPlaylistsCallCount == 1)
        await gate.open()
        await first.value
        await second.value

        #expect(sut.loadingState == .loaded)
        #expect(sut.playlists.map(\.playlistId) == ["PL1"])
        await sut.load()
        #expect(client.userPlaylistsCallCount == 1)

        client.gate = nil
        await sut.refresh()
        #expect(client.userPlaylistsCallCount == 2)
    }

    /// What the page asked for before a refresh turns out to be.
    enum LateAnswer: CaseIterable {
        case page
        case lastPage
        case failure
    }

    @Test("History drops a page that lands after a refresh", arguments: LateAnswer.allCases)
    func historyDropsPageFromBeforeRefresh(answer: LateAnswer) async {
        let client = SingleFlightYouTubeClient()
        client.historyFeed = YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "old")], continuation: "old-page")
        let sut = YouTubeHistoryViewModel(client: client)
        await sut.load()

        await self.answerLate(answer, client: client, loadMore: sut.loadMore) {
            client.historyFeed = YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "new")], continuation: "new-page")
            await sut.refresh()
        }

        #expect(sut.videos.map(\.videoId) == ["new"])
        #expect(sut.hasMoreVideos)
        #expect(sut.loadingState == .loaded)
    }

    @Test("Subscriptions drop a page that lands after a refresh", arguments: LateAnswer.allCases)
    func subscriptionsDropPageFromBeforeRefresh(answer: LateAnswer) async {
        let client = SingleFlightYouTubeClient()
        client.subscriptionsFeed = YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "old")], continuation: "old-page")
        let sut = YouTubeSubscriptionsViewModel(client: client)
        await sut.load()

        await self.answerLate(answer, client: client, loadMore: sut.loadMore) {
            client.subscriptionsFeed = YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "new")], continuation: "new-page")
            await sut.refresh()
        }

        #expect(sut.videos.map(\.videoId) == ["new"])
        #expect(sut.hasMoreVideos)
        #expect(sut.loadingState == .loaded)
    }

    @Test("Home drops a page that lands after a refresh", arguments: LateAnswer.allCases)
    func homeDropsPageFromBeforeRefresh(answer: LateAnswer) async {
        let client = SingleFlightYouTubeClient()
        client.hasMoreHomeFeed = true
        client.homeBundle = YouTubeHomeBundle(
            feed: YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "old")], continuation: "old-page"),
            chips: [],
            shelves: []
        )
        let sut = YouTubeHomeViewModel(client: client)
        await sut.load()

        await self.answerLate(answer, client: client, loadMore: sut.loadMore) {
            client.homeBundle = YouTubeHomeBundle(
                feed: YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "new")], continuation: "new-page"),
                chips: [],
                shelves: []
            )
            await sut.refresh()
        }

        #expect(sut.videos.map(\.videoId) == ["new"])
        #expect(sut.hasMoreVideos)
        #expect(sut.loadingState == .loaded)
    }

    /// Holds the next page back, refreshes, then lets the page answer.
    private func answerLate(
        _ answer: LateAnswer,
        client: SingleFlightYouTubeClient,
        loadMore: @escaping @MainActor () async -> Void,
        refresh: @MainActor () async -> Void
    ) async {
        let page = YouTubeFeed(videos: [MockYouTubeClient.makeVideo(videoId: "late")], continuation: "late-page")
        switch answer {
        case .page:
            client.feedContinuation = page
            client.homeFeedContinuation = page
        case .lastPage:
            break
        case .failure:
            client.continuationError = YTMusicError.networkError(underlying: URLError(.timedOut))
        }
        let gate = AsyncGate()
        client.gate = gate
        let late = Task { await loadMore() }
        await self.waitUntil(client.continuationCallCount == 1, "next page requested")

        client.gate = nil
        await refresh()
        await gate.open()
        await late.value
    }

    private func waitUntil(_ condition: @autoclosure () -> Bool, _ description: String) async {
        for _ in 0 ..< 1000 {
            if condition() {
                return
            }
            await Task.yield()
        }
        Issue.record("Timed out waiting for \(description)")
    }
}

// MARK: - SingleFlightYouTubeClient

@MainActor
private final class SingleFlightYouTubeClient: YouTubeClientProtocol {
    var gate: AsyncGate?

    var homeBundle = YouTubeHomeBundle(feed: .empty, chips: [], shelves: [])
    var homeFeedContinuation: YouTubeFeed?
    var homeTopicFeed = YouTubeFeed.empty
    var hasMoreHomeFeed = false

    var searchResponse = YouTubeSearchResponse.empty
    var searchContinuation: YouTubeSearchResponse?
    var watchNextData = WatchNextData.empty
    var commentsPage = YouTubeCommentsPage.empty
    var channelDetail: YouTubeChannelDetail?
    var playlistDetail: YouTubePlaylistDetail?
    var destinationFeed = YouTubeFeed.empty
    var shorts: [YouTubeVideo] = []
    var feedContinuation = YouTubeFeed.empty
    var continuationError: (any Error)?
    var subscriptionsFeed = YouTubeFeed.empty
    var subscribedChannels: [YouTubeChannel] = []
    var historyFeed = YouTubeFeed.empty
    var userPlaylists: [YouTubePlaylist] = []

    func resetSessionStateForAccountSwitch() {
        self.homeBundle = YouTubeHomeBundle(feed: YouTubeFeed(videos: self.homeBundle.feed.videos, continuation: nil), chips: self.homeBundle.chips, shelves: self.homeBundle.shelves)
        self.homeFeedContinuation = nil
        self.hasMoreHomeFeed = false
        self.searchContinuation = nil
    }

    private(set) var historyCallCount = 0
    private(set) var subscriptionsFeedCallCount = 0
    private(set) var subscribedChannelsCallCount = 0
    private(set) var shortsCallCount = 0
    private(set) var destinationFeedCallCount = 0
    private(set) var requestedDestinations: [YouTubeDestination] = []
    private(set) var channelCallCount = 0
    private(set) var playlistCallCount = 0
    private(set) var userPlaylistsCallCount = 0
    private(set) var continuationCallCount = 0

    func getHomeBundle(forceRefresh _: Bool) async throws -> YouTubeHomeBundle {
        try await self.waitIfNeeded()
        return self.homeBundle
    }

    func getHomeFeedContinuation() async throws -> YouTubeFeed? {
        self.continuationCallCount += 1
        try await self.waitIfNeeded()
        if let continuationError {
            throw continuationError
        }
        let continuation = self.homeFeedContinuation
        self.homeFeedContinuation = nil
        return continuation
    }

    func getHomeTopicFeed(continuation _: String, forceRefresh _: Bool) async throws -> YouTubeFeed {
        try await self.waitIfNeeded()
        return self.homeTopicFeed
    }

    func search(query _: String, filter _: YouTubeSearchFilter, filterParams _: String?) async throws -> YouTubeSearchResponse {
        try await self.waitIfNeeded()
        return self.searchResponse
    }

    func getSearchContinuation(continuation _: String) async throws -> YouTubeSearchResponse? {
        try await self.waitIfNeeded()
        let continuation = self.searchContinuation
        self.searchContinuation = nil
        return continuation
    }

    func getWatchNext(videoId _: String) async throws -> WatchNextData {
        try await self.waitIfNeeded()
        return self.watchNextData
    }

    func getWatchPage(videoId _: String) async throws -> YouTubeWatchPage {
        try await self.waitIfNeeded()
        return YouTubeWatchPage(data: self.watchNextData, askBootstrap: nil)
    }

    func loadAskConversation(
        from _: YouTubeAskBootstrap
    ) async throws -> YouTubeAskConversation {
        try await self.waitIfNeeded()
        return YouTubeAskConversation.testing()
    }

    func continueAskConversation(
        _ conversation: YouTubeAskConversation,
        selecting _: YouTubeAskSuggestion.ID
    ) async throws -> YouTubeAskConversation {
        try await self.waitIfNeeded()
        return conversation
    }

    func continueAskConversation(
        _ conversation: YouTubeAskConversation,
        submitting _: String,
        playerOffsetMilliseconds _: Int64
    ) async throws -> YouTubeAskConversation {
        conversation
    }

    func getComments(continuation _: String) async throws -> YouTubeCommentsPage {
        try await self.waitIfNeeded()
        return self.commentsPage
    }

    func postComment(text _: String, createCommentParams _: String) async throws {
        try await self.waitIfNeeded()
    }

    func postCommentReply(text _: String, createReplyParams _: String) async throws {
        try await self.waitIfNeeded()
    }

    func performCommentAction(_: String) async throws {
        try await self.waitIfNeeded()
    }

    func getChannel(channelId: String) async throws -> YouTubeChannelDetail {
        self.channelCallCount += 1
        try await self.waitIfNeeded()
        if let channelDetail {
            return channelDetail
        }
        return YouTubeChannelDetail(channel: YouTubeChannel(channelId: channelId, name: "Mock Channel"), videos: [])
    }

    func getPlaylist(playlistId: String) async throws -> YouTubePlaylistDetail {
        self.playlistCallCount += 1
        try await self.waitIfNeeded()
        if let playlistDetail {
            return playlistDetail
        }
        return YouTubePlaylistDetail(playlist: YouTubePlaylist(playlistId: playlistId, title: "Mock Playlist"), videos: [])
    }

    func getDestinationFeed(_ destination: YouTubeDestination) async throws -> YouTubeFeed {
        self.destinationFeedCallCount += 1
        self.requestedDestinations.append(destination)
        try await self.waitIfNeeded()
        return self.destinationFeed
    }

    func getShorts() async throws -> [YouTubeVideo] {
        self.shortsCallCount += 1
        try await self.waitIfNeeded()
        return self.shorts
    }

    func getPrivateFeedContinuation(continuation _: String) async throws -> YouTubeFeed {
        self.continuationCallCount += 1
        try await self.waitIfNeeded()
        if let continuationError {
            throw continuationError
        }
        return self.feedContinuation
    }

    func getSubscriptionsFeed() async throws -> YouTubeFeed {
        self.subscriptionsFeedCallCount += 1
        try await self.waitIfNeeded()
        return self.subscriptionsFeed
    }

    func getSubscribedChannels() async throws -> [YouTubeChannel] {
        self.subscribedChannelsCallCount += 1
        try await self.waitIfNeeded()
        return self.subscribedChannels
    }

    func getHistory(forceRefresh _: Bool) async throws -> YouTubeFeed {
        self.historyCallCount += 1
        try await self.waitIfNeeded()
        return self.historyFeed
    }

    func getUserPlaylists() async throws -> [YouTubePlaylist] {
        self.userPlaylistsCallCount += 1
        try await self.waitIfNeeded()
        return self.userPlaylists
    }

    func rateVideo(videoId _: String, rating _: YouTubeRating) async throws {
        try await self.waitIfNeeded()
    }

    func modifyNotificationPreference(params _: String) async throws {}

    func setPlaylistSaved(_: Bool, playlistId _: String) async throws {}

    func getTranscriptTracks(videoId _: String) async throws -> [YouTubeTranscriptTrack] {
        []
    }

    func getTranscript(_: YouTubeTranscriptTrack) async throws -> String {
        ""
    }

    func getNotifications() async throws -> [YouTubeNotification] {
        []
    }

    func getLiveChat(continuation _: String) async throws -> YouTubeLiveChatPage {
        YouTubeLiveChatPage(messages: [], continuation: nil, timeoutMs: 5000, sendParams: nil)
    }

    func sendLiveChatMessage(text _: String, params _: String) async throws {}

    func setSubscribed(_: Bool, channelId _: String) async throws {
        try await self.waitIfNeeded()
    }

    func addToWatchLater(videoId _: String) async throws {
        try await self.waitIfNeeded()
    }

    func removeFromWatchLater(videoId _: String) async throws {
        try await self.waitIfNeeded()
    }

    func getAddToPlaylistOptions(videoId _: String) async throws -> AddToPlaylistMenu {
        try await self.waitIfNeeded()
        return AddToPlaylistMenu(title: nil, options: [], canCreatePlaylist: false)
    }

    func addToPlaylist(videoId _: String, playlistId _: String) async throws {
        try await self.waitIfNeeded()
    }

    func removeFromPlaylist(videoId _: String, playlistId _: String) async throws {
        try await self.waitIfNeeded()
    }

    func getChannelTab(channelId _: String, params _: String) async throws -> YouTubeChannelTabPage {
        try await self.waitIfNeeded()
        return YouTubeChannelTabPage()
    }

    func getChannelTabContinuation(_: String) async throws -> YouTubeChannelTabPage {
        try await self.waitIfNeeded()
        return YouTubeChannelTabPage()
    }

    func getChannelAbout(continuation _: String) async throws -> YouTubeChannelAbout {
        try await self.waitIfNeeded()
        return YouTubeChannelAbout()
    }

    func sendFeedback(token _: String) async throws {
        try await self.waitIfNeeded()
    }

    func getSearchHistory() async throws -> [String] {
        try await self.waitIfNeeded()
        return []
    }

    func removeSearchHistoryEntry(query _: String) async throws {
        try await self.waitIfNeeded()
    }

    private func waitIfNeeded() async throws {
        if Task.isCancelled {
            throw CancellationError()
        }
        if let gate {
            await gate.wait()
        }
        if Task.isCancelled {
            throw CancellationError()
        }
    }
}
