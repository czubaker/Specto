import Testing
@testable import Specto

@Suite("YouTubeViewModelStore", .serialized, .tags(.viewModel))
@MainActor
struct YouTubeViewModelStoreTests {
    @Test("The window reaches the watch page on top of the stack")
    func watchPageOnTopFollowsTheStack() {
        let client = MockYouTubeClient()
        let sut = YouTubeViewModelStore(client: client)
        func page(_ videoId: String) -> YouTubeViewModelStore.WatchPage {
            .init(
                videoId: videoId,
                ask: YouTubeAskViewModel(videoID: videoId, client: client),
                lyrics: YouTubeLyricsViewModel(videoId: videoId, title: videoId, channelName: nil)
            )
        }
        let first = page("first")
        let second = page("second")

        sut.navigationPath = [.watch(MockYouTubeClient.makeVideo(videoId: "first"))]
        sut.registerWatchPage(first)
        #expect(sut.watchPageOnTop?.ask === first.ask)
        #expect(sut.watchPageOnTop?.lyrics === first.lyrics)

        // A channel covers the watch page, which reports no disappearance.
        sut.navigationPath.append(.channel(channelId: "UCtest"))
        #expect(sut.watchPageOnTop == nil)

        // A related video on top, then Back to the first one.
        sut.navigationPath.append(.watch(MockYouTubeClient.makeVideo(videoId: "second")))
        sut.registerWatchPage(second)
        #expect(sut.watchPageOnTop?.ask === second.ask)
        sut.navigationPath.removeLast(2)
        sut.unregisterWatchPage(ask: second.ask)
        #expect(sut.watchPageOnTop?.ask === first.ask)

        // Leaving the stack drops the page even unreported.
        sut.navigationPath = []
        #expect(sut.watchPageOnTop == nil)
        #expect(sut.watchPages.isEmpty)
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
