import Testing
@testable import Kaset

@Suite("YouTubeViewModelStore", .serialized, .tags(.viewModel))
@MainActor
struct YouTubeViewModelStoreTests {
    @Test("The toolbar's Ask follows the watch page on top of the stack")
    func watchPageAskFollowsTopOfStack() {
        let client = MockYouTubeClient()
        let sut = YouTubeViewModelStore(client: client)
        let first = MockYouTubeClient.makeVideo(videoId: "first")
        let second = MockYouTubeClient.makeVideo(videoId: "second")
        let firstAsk = YouTubeAskViewModel(videoID: "first", client: client)
        let secondAsk = YouTubeAskViewModel(videoID: "second", client: client)

        sut.navigationPath = [.watch(first)]
        sut.registerWatchPageAsk(firstAsk, videoId: "first")
        #expect(sut.watchPageAskOnTop === firstAsk)

        // A channel covers the watch page, which reports no disappearance.
        sut.navigationPath.append(.channel(channelId: "UCtest"))
        #expect(sut.watchPageAskOnTop == nil)

        // A related video on top, then Back to the first one.
        sut.navigationPath.append(.watch(second))
        sut.registerWatchPageAsk(secondAsk, videoId: "second")
        #expect(sut.watchPageAskOnTop === secondAsk)
        sut.navigationPath.removeLast(2)
        sut.unregisterWatchPageAsk(secondAsk)
        #expect(sut.watchPageAskOnTop === firstAsk)

        // Leaving the stack drops the page's conversation even unreported.
        sut.navigationPath = []
        #expect(sut.watchPageAskOnTop == nil)
        #expect(sut.watchPageAsks.isEmpty)
    }

    @Test("Guest refresh reloads public video feeds")
    func guestRefreshReloadsPublicVideoFeeds() async {
        let client = MockYouTubeClient()
        client.homeFeed = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "guest-home")],
            continuation: nil
        )
        client.destinationFeed = YouTubeFeed(
            videos: [MockYouTubeClient.makeVideo(videoId: "guest-explore")],
            continuation: nil
        )
        client.shorts = [MockYouTubeClient.makeVideo(videoId: "guest-short", isShort: true)]
        let sut = YouTubeViewModelStore(client: client)

        await sut.refreshGuestContent()

        #expect(client.homeFeedCallCount == 1)
        #expect(client.destinationFeedCallCount == 1)
        #expect(client.lastDestination == .gaming)
        #expect(client.shortsCallCount == 1)
        #expect(sut.home.videos.map(\.videoId) == ["guest-home"])
        #expect(sut.explore.videos.map(\.videoId) == ["guest-explore"])
        #expect(sut.shorts.shorts.map(\.videoId) == ["guest-short"])
    }
}
