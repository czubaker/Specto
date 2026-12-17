import Testing
@testable import Specto

@Suite("YouTube tab pages", .tags(.viewModel))
@MainActor
struct YouTubeTabPagesTests {
    private static func watch(_ videoId: String) -> YouTubeRoute {
        .watch(MockYouTubeClient.makeVideo(videoId: videoId))
    }

    @Test("A tab comes back with the pages it was left on")
    func tabKeepsItsPages() {
        var sut = YouTubeTabPages()
        let path: [YouTubeRoute] = [.channel(channelId: "UCtest"), .playlist(playlistId: "PLtest")]

        sut.remember(path, for: .subscriptions)

        #expect(sut.path(for: .subscriptions, playingVideoID: nil) == path)
        #expect(sut.path(for: .home, playingVideoID: nil).isEmpty)
    }

    @Test("A tab left on its first page comes back on it")
    func emptyPathReplacesTheKeptOne() {
        var sut = YouTubeTabPages()
        sut.remember([.channel(channelId: "UCtest")], for: .home)

        sut.remember([], for: .home)

        #expect(sut.path(for: .home, playingVideoID: nil).isEmpty)
    }

    @Test("A video's page comes back only on top, while its video is the one playing")
    func videoPageNeedsItsVideoPlaying() {
        var sut = YouTubeTabPages()
        let path = [Self.watch("first"), .channel(channelId: "UCtest"), Self.watch("second")]
        sut.remember(path, for: .home)

        #expect(sut.path(for: .home, playingVideoID: "second") == [.channel(channelId: "UCtest"), Self.watch("second")])
        // Stopped, or another video since: no page that would start one.
        #expect(sut.path(for: .home, playingVideoID: nil) == [.channel(channelId: "UCtest")])
        #expect(sut.path(for: .home, playingVideoID: "other") == [.channel(channelId: "UCtest")])
        // A video page under another page would take the video out of sight.
        #expect(sut.path(for: .home, playingVideoID: "first") == [.channel(channelId: "UCtest")])
    }

    @Test("A video's page under another page is left out")
    func coveredVideoPageIsLeftOut() {
        var sut = YouTubeTabPages()
        sut.remember([Self.watch("first"), .channel(channelId: "UCtest")], for: .subscriptions)

        #expect(sut.path(for: .subscriptions, playingVideoID: "first") == [.channel(channelId: "UCtest")])
    }

    @Test("Search keeps no page")
    func searchKeepsNothing() {
        var sut = YouTubeTabPages()

        sut.remember([.channel(channelId: "UCtest")], for: .search)

        #expect(sut.path(for: .search, playingVideoID: nil).isEmpty)
    }

    @Test("Another account starts with no pages kept")
    func removeAllForgetsEveryTab() {
        var sut = YouTubeTabPages()
        sut.remember([.channel(channelId: "UCtest")], for: .home)
        sut.remember([.playlist(playlistId: "PLtest")], for: .playlists)

        sut.removeAll()

        #expect(sut == YouTubeTabPages())
    }

    @Test("The store swaps the path as the tab changes")
    func storeSwapsThePath() {
        let sut = YouTubeViewModelStore(client: MockYouTubeClient())
        let homePath: [YouTubeRoute] = [.channel(channelId: "UChome")]
        let subscriptionsPath: [YouTubeRoute] = [.playlist(playlistId: "PLsubs")]

        sut.navigationPath = homePath
        sut.changeTab(from: .home, to: .subscriptions, restoredPath: nil, playingVideoID: nil)
        #expect(sut.navigationPath.isEmpty)

        sut.navigationPath = subscriptionsPath
        sut.changeTab(from: .subscriptions, to: .home, restoredPath: nil, playingVideoID: nil)
        #expect(sut.navigationPath == homePath)

        sut.changeTab(from: .home, to: .subscriptions, restoredPath: nil, playingVideoID: nil)
        #expect(sut.navigationPath == subscriptionsPath)
    }

    @Test("The page Search covered wins over the pages kept for its tab")
    func storeTakesSearchsRestoredPath() {
        let sut = YouTubeViewModelStore(client: MockYouTubeClient())
        let restored: [YouTubeRoute] = [.channel(channelId: "UCcovered")]

        sut.navigationPath = [.playlist(playlistId: "PLresult")]
        sut.changeTab(from: .search, to: .home, restoredPath: restored, playingVideoID: nil)

        #expect(sut.navigationPath == restored)
        // What was open over Search's results is not kept.
        sut.changeTab(from: .home, to: .search, restoredPath: nil, playingVideoID: nil)
        #expect(sut.navigationPath.isEmpty)
    }

    @Test("Another account's store starts every tab on its first page")
    func accountChangeForgetsThePages() {
        let sut = YouTubeViewModelStore(client: MockYouTubeClient())
        sut.navigationPath = [.channel(channelId: "UChome")]
        sut.changeTab(from: .home, to: .subscriptions, restoredPath: nil, playingVideoID: nil)

        sut.resetForAccountChange()
        sut.changeTab(from: .subscriptions, to: .home, restoredPath: nil, playingVideoID: nil)

        #expect(sut.navigationPath.isEmpty)
    }

    @Test("A picked tab's stack sees none of the old tab's pages until the tab change hands them over")
    func newStackStartsEmptyUntilTheTabChange() {
        let sut = YouTubeViewModelStore(client: MockYouTubeClient())
        let homePath = [Self.watch("playing")]
        sut.navigationPath = homePath

        // Subscriptions' stack is built before the tab change runs: no video page of Home's
        // there to take the playing video and give it up again.
        #expect(sut.path(for: .subscriptions).isEmpty)
        #expect(sut.path(for: .home) == homePath)
        sut.setPath([.channel(channelId: "UCstray")], for: .subscriptions)
        #expect(sut.navigationPath == homePath)

        sut.changeTab(from: .home, to: .subscriptions, restoredPath: nil, playingVideoID: "playing")
        #expect(sut.path(for: .home).isEmpty)
        #expect(sut.path(for: .subscriptions).isEmpty)

        // Back on Home its kept page reaches Home's stack only, once the change ran.
        sut.changeTab(from: .subscriptions, to: .home, restoredPath: nil, playingVideoID: "playing")
        #expect(sut.path(for: .home) == homePath)
        #expect(sut.path(for: .subscriptions).isEmpty)
    }

    @Test("A stack that comes up on a tab with no tab change keeps the path")
    func showingATabKeepsThePath() {
        let sut = YouTubeViewModelStore(client: MockYouTubeClient())
        let path: [YouTubeRoute] = [.channel(channelId: "UClaunch")]
        sut.navigationPath = path

        sut.showsTab(.history)

        #expect(sut.path(for: .history) == path)
        #expect(sut.navigationPath == path)
    }

    @Test("Picking the Shorts tab on its first page asks for a short, once")
    func shortsTabPickedByHand() {
        let sut = YouTubeViewModelStore(client: MockYouTubeClient())

        sut.changeTab(from: .home, to: .shorts, restoredPath: nil, playingVideoID: nil)

        #expect(sut.takeShortsArrivalByHand())
        // Asked once: the page coming back later (another source, another account) waits.
        #expect(!sut.takeShortsArrivalByHand())
    }

    @Test("Shorts shown without a pick of its tab, or with a page kept on it, waits for a hand")
    func shortsShownOtherwiseWaits() {
        let sut = YouTubeViewModelStore(client: MockYouTubeClient())
        // A launch, or Last Used: no tab change.
        #expect(!sut.takeShortsArrivalByHand())

        // A page kept on the Shorts tab comes back with it.
        sut.changeTab(from: .home, to: .shorts, restoredPath: nil, playingVideoID: nil)
        _ = sut.takeShortsArrivalByHand()
        sut.navigationPath = [.channel(channelId: "UCshorts")]
        sut.changeTab(from: .shorts, to: .home, restoredPath: nil, playingVideoID: nil)
        sut.changeTab(from: .home, to: .shorts, restoredPath: nil, playingVideoID: nil)
        #expect(!sut.takeShortsArrivalByHand())

        // Another tab picked: nothing for Shorts.
        sut.changeTab(from: .shorts, to: .subscriptions, restoredPath: nil, playingVideoID: nil)
        #expect(!sut.takeShortsArrivalByHand())
    }
}
