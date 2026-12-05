import Foundation
import Testing
@testable import Specto

// MARK: - YouTubeHomeGuestFeedsTests

/// The Guest's YouTube Home (ADR-0071): Continue Watching, then New From
/// Subscriptions, then YouTube's public rails.
@Suite("YouTubeHomeViewModel Guest feeds", .serialized, .tags(.viewModel), .timeLimit(.minutes(1)))
@MainActor
struct YouTubeHomeGuestFeedsTests {
    let mockClient: MockYouTubeClient
    let sut: YouTubeHomeViewModel

    init() {
        self.mockClient = MockYouTubeClient()
        self.mockClient.homeFeed = .empty
        self.mockClient.homeChips = []
        self.mockClient.homeShelves = []
        self.mockClient.destinationFeed = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "public")],
            continuation: nil
        )
        self.mockClient.historyFeed = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "resume", watchedPercent: 40)],
            continuation: nil
        )
        self.sut = YouTubeHomeViewModel(client: self.mockClient)
    }

    private var subscriptionsRail: YouTubeHomeSection {
        YouTubeHomeSection(
            id: YouTubeClient.guestSubscriptionsRailID,
            title: "New From Subscriptions",
            videos: [MockYouTubeClient.makeVideo(videoId: "new-upload")],
            kind: .shelf
        )
    }

    private static let publicRailIDs = ["guest-news", "guest-sports", "guest-gaming", "guest-learning"]

    private func waitForRail() async {
        for _ in 0 ..< 1000 where !self.sut.sections.contains(where: { $0.id == YouTubeClient.guestSubscriptionsRailID }) {
            await Task.yield()
        }
    }

    @Test("The Guest's own rails come first, then the public rails")
    func guestRailsThenPublicRails() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()
        await self.waitForRail()

        #expect(self.sut.loadingState == .loaded)
        #expect(self.sut.sections.map(\.id) == ["continue-watching", YouTubeClient.guestSubscriptionsRailID] + Self.publicRailIDs)
        #expect(self.mockClient.guestSubscriptionsRailRequests == [false])
    }

    @Test("A rail that lands after the public rails takes its place after Continue Watching")
    func lateRailSlotsInAfterContinueWatching() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail
        self.mockClient.holdsGuestSubscriptionsRail = true

        await self.sut.load()
        #expect(self.sut.sections.map(\.id) == ["continue-watching"] + Self.publicRailIDs)

        self.mockClient.releaseGuestSubscriptionsRail()
        await self.waitForRail()

        #expect(self.sut.sections.map(\.id) == ["continue-watching", YouTubeClient.guestSubscriptionsRailID] + Self.publicRailIDs)
    }

    @Test("Without Continue Watching the rail leads, and public rails still follow")
    func railWithoutContinueWatching() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.historyFeed = .empty
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()
        await self.waitForRail()

        #expect(self.sut.sections.map(\.id) == [YouTubeClient.guestSubscriptionsRailID] + Self.publicRailIDs)
    }

    @Test("Refresh asks for fresh feeds")
    func refreshForcesFeeds() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()
        await self.waitForRail()
        await self.sut.refresh()
        await self.waitForRail()

        #expect(self.mockClient.guestSubscriptionsRailRequests == [false, true])
        #expect(self.sut.sections.filter { $0.id == YouTubeClient.guestSubscriptionsRailID }.count == 1)
    }

    @Test("Empty topics still lead to the public rails after the Guest's own")
    func emptyTopicsThenPublicRails() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail
        // More chips than the first batch, all empty: the rest are walked too.
        self.mockClient.homeChips = ["a", "b", "c"].map { YouTubeHomeChip(title: $0, continuation: "tok-\($0)") }

        await self.sut.load()
        await self.waitForRail()

        #expect(self.mockClient.requestedTopicContinuations.sorted() == ["tok-a", "tok-b", "tok-c"])
        #expect(!self.sut.hasMoreTopicRails)
        #expect(self.sut.sections.map(\.id) == ["continue-watching", YouTubeClient.guestSubscriptionsRailID] + Self.publicRailIDs)
    }

    @Test("The footer takes no topics while Home walks them, so a topic rail isn't dropped for the public ones")
    func footerWaitsForTopicWalk() async {
        self.mockClient.usesGuestLibrary = true
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail
        self.mockClient.homeChips = ["a", "b", "c", "d", "e", "f"].map {
            YouTubeHomeChip(title: $0, continuation: "tok-\($0)")
        }
        self.mockClient.homeTopicFeeds["tok-e"] = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "topic-video")],
            continuation: nil
        )
        // Hold the walk on chip c, past the first batch.
        let gate = TopicGate()
        self.mockClient.beforeTopicReturn = { continuation in
            if continuation == "tok-c" {
                await gate.wait()
            }
        }

        let loading = Task { await self.sut.load() }
        await gate.waitUntilHeld()
        // The walk is on chip c, with chips left for the footer to take.
        #expect(self.mockClient.requestedTopicContinuations.contains("tok-c"))
        #expect(self.sut.hasMoreTopicRails)
        #expect(self.sut.isLoadingTopicRails)
        await self.sut.loadMoreTopicRails()
        #expect(!self.mockClient.requestedTopicContinuations.contains("tok-e"))

        await gate.open()
        await loading.value
        await self.waitForRail()

        #expect(self.mockClient.requestedTopicContinuations.sorted() == ["tok-a", "tok-b", "tok-c", "tok-d", "tok-e", "tok-f"])
        #expect(self.sut.sections.contains { $0.id == "topic-e" })
        #expect(!self.sut.sections.contains { Self.publicRailIDs.contains($0.id) })
        #expect(!self.sut.isLoadingTopicRails)
    }

    @Test("A watch made while the Guest's Home loaded still refreshes Continue Watching after the public rails")
    func pendingWatchAfterPublicRails() async {
        let delay = YouTubeHomeViewModel.continueWatchingRefreshDelay
        let retryDelay = YouTubeHomeViewModel.continueWatchingRefreshRetryDelay
        YouTubeHomeViewModel.continueWatchingRefreshDelay = .zero
        YouTubeHomeViewModel.continueWatchingRefreshRetryDelay = .zero
        defer {
            YouTubeHomeViewModel.continueWatchingRefreshDelay = delay
            YouTubeHomeViewModel.continueWatchingRefreshRetryDelay = retryDelay
        }
        self.mockClient.usesGuestLibrary = true
        self.mockClient.historyForceRefreshFeed = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "resume", watchedPercent: 90)],
            continuation: nil
        )

        // The Guest watched, then opened Home: the refresh waits for the load.
        self.sut.refreshContinueWatching(forGeneration: 1)
        await self.sut.load()
        for _ in 0 ..< 200 where self.resumePercent != 90 {
            try? await Task.sleep(for: .milliseconds(10))
        }

        #expect(self.resumePercent == 90)
        #expect(self.mockClient.getHistoryForceRefreshCount == 1)
        #expect(self.sut.sections.map(\.id) == ["continue-watching"] + Self.publicRailIDs)
    }

    private var resumePercent: Int? {
        self.sut.sections.first { $0.kind == .continueWatching }?.videos.first?.watchedPercent
    }

    @Test("A Google account's Home neither asks for the rail nor adds public rails to its own")
    func accountHomeUnchanged() async {
        self.mockClient.guestSubscriptionsRail = self.subscriptionsRail

        await self.sut.load()

        #expect(self.mockClient.guestSubscriptionsRailRequests.isEmpty)
        #expect(self.sut.sections.map(\.id) == ["continue-watching"])
        #expect(self.mockClient.destinationFeedCallCount == 0)
    }
}

// MARK: - TopicGate

/// Holds a topic request until opened.
private actor TopicGate {
    private var isOpen = false
    private var isHolding = false
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var holdWaiters: [CheckedContinuation<Void, Never>] = []

    func wait() async {
        guard !self.isOpen else { return }
        self.isHolding = true
        let holdWaiters = self.holdWaiters
        self.holdWaiters = []
        holdWaiters.forEach { $0.resume() }
        await withCheckedContinuation { self.waiters.append($0) }
    }

    /// Returns once a request is held.
    func waitUntilHeld() async {
        guard !self.isHolding else { return }
        await withCheckedContinuation { self.holdWaiters.append($0) }
    }

    func open() {
        self.isOpen = true
        let waiters = self.waiters
        self.waiters = []
        waiters.forEach { $0.resume() }
    }
}
