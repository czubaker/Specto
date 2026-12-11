import Foundation
import Testing
@testable import Specto

/// While the Guest is active, `YouTubeClient` answers account methods from the
/// Guest library without touching the network (ADR-0069).
@Suite(.serialized, .tags(.api))
@MainActor
struct GuestYouTubeClientTests {
    private struct Harness {
        let client: YouTubeClient
        let library: GuestLibrary
        let authService: AuthService
        let session: URLSession
        let server: MockServer

        func requestCount() -> Int {
            self.server.requestCount
        }
    }

    /// Answers every request with 500 and counts them.
    private final class MockServer: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0

        var requestCount: Int {
            self.lock.withLock { self.count }
        }

        func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
            self.lock.withLock { self.count += 1 }
            guard let url = request.url,
                  let response = HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)
            else { throw URLError(.badURL) }
            return (response, Data(#"{}"#.utf8))
        }
    }

    private func makeGuestHarness(store: GuestLibraryStore = GuestLibraryStore(directory: nil)) async -> Harness {
        let webKitManager = WebKitManager.makeTestInstance()
        let authService = AuthService(webKitManager: webKitManager)
        await authService.checkLoginStatus()

        let session = MockURLProtocol.makeMockSession()
        let server = MockServer()
        MockURLProtocol.setRequestHandler(for: session) { request in
            try server.respond(to: request)
        }
        let library = GuestLibrary(store: store)
        let client = YouTubeClient(
            authService: authService,
            webKitManager: webKitManager,
            session: session,
            cache: APICache(),
            guestLibrary: library
        )
        return Harness(client: client, library: library, authService: authService, session: session, server: server)
    }

    private func video(_ id: String, isShort: Bool = false) -> YouTubeVideo {
        MockYouTubeClient.makeVideo(videoId: id, title: "Video \(id)", isShort: isShort)
    }

    @Test("Liked videos and Watch Later are read from this Mac")
    func likedAndWatchLaterReadLocally() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberVideos([self.video("a"), self.video("b")])

        try await harness.client.rateVideo(videoId: "a", rating: .like)
        try await harness.client.addToWatchLater(videoId: "b")

        let liked = try await harness.client.getPlaylist(playlistId: "VL" + YouTubeClient.likedVideosPlaylistId)
        #expect(liked.videos.map(\.videoId) == ["a"])
        #expect(liked.videos.first?.title == "Video a")
        let watchLater = try await harness.client.getPlaylist(playlistId: YouTubeClient.watchLaterPlaylistId)
        #expect(watchLater.videos.map(\.videoId) == ["b"])
        #expect(harness.requestCount() == 0)

        let state = try #require(harness.client.guestVideoState(videoId: "a"))
        #expect(state.rating == .like)
        #expect(!state.isInWatchLater)
        #expect(harness.client.guestVideoState(videoId: "b")?.isInWatchLater == true)

        try await harness.client.removeFromWatchLater(videoId: "b")
        #expect(try await harness.client.getPlaylist(playlistId: "WL").videos.isEmpty)
    }

    @Test("Rating an unseen video keeps a placeholder when its metadata can't load")
    func unseenVideoKeepsPlaceholder() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }

        try await harness.client.rateVideo(videoId: "unseen", rating: .like)

        #expect(harness.library.youTubeRating(videoId: "unseen") == .like)
        #expect(harness.library.likedVideos.first?.title == "unseen")
    }

    @Test("The Save menu lists Watch Later, then the Guest's playlists, and saves to them locally")
    func saveMenuUsesLocalPlaylists() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberVideo(self.video("a"))
        let id = harness.library.createVideoPlaylist(title: "Road", videos: [])

        try await harness.client.addToPlaylist(videoId: "a", playlistId: id)
        let menu = try await harness.client.getAddToPlaylistOptions(videoId: "a")
        #expect(menu.options.map(\.playlistId) == [YouTubeClient.watchLaterPlaylistId, id])
        #expect(menu.options.map(\.isSelected) == [false, true])
        #expect(try await harness.client.getUserPlaylists().map(\.playlistId) == [id])
        #expect(try await harness.client.getPlaylist(playlistId: id).videos.map(\.videoId) == ["a"])

        try await harness.client.removeFromPlaylist(videoId: "a", playlistId: id)
        #expect(try await harness.client.getPlaylist(playlistId: id).videos.isEmpty)
        await #expect(throws: YTMusicError.self) {
            try await harness.client.removeFromPlaylist(videoId: "a", playlistId: id)
        }
        #expect(harness.requestCount() == 0)
    }

    @Test("Save to Playlist starts with the Guest's Watch Later, checked from this Mac, and edits it there")
    func saveMenuWatchLaterEntry() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberVideos([self.video("a"), self.video("b")])
        let id = harness.library.createVideoPlaylist(title: "Road", videos: [])
        try await harness.client.addToWatchLater(videoId: "a")
        let player = YouTubePlayerService(playbackController: MockYouTubeWatchPlaybackController(), leaveVideoBehavior: { .stop })
        player.youtubeClient = harness.client
        player.play(video: self.video("a"))
        let membership = YouTubePlaylistMembership(actions: YouTubeVideoActions(client: harness.client))

        // The video playing: Watch Later is the player's, which the Guest's library set.
        await membership.load(for: self.video("a"), player: player)
        #expect(player.isInWatchLater)
        #expect(membership.entries(for: self.video("a"), player: player).map(\.id) == [YouTubeClient.watchLaterPlaylistId, id])
        #expect(membership.entries(for: self.video("a"), player: player).map(\.isChecked) == [true, false])
        if let watchLater = membership.entries(for: self.video("a"), player: player).first {
            await membership.pick(watchLater, for: self.video("a"), player: player)
        }
        #expect(!player.isInWatchLater)
        #expect(!harness.library.isInWatchLater(videoId: "a"))

        // Another video: straight to the Guest's library.
        await membership.load(for: self.video("b"), player: player)
        if let watchLater = membership.entries(for: self.video("b"), player: player).first {
            #expect(!watchLater.isChecked)
            await membership.pick(watchLater, for: self.video("b"), player: player)
        }
        #expect(harness.library.isInWatchLater(videoId: "b"))
        #expect(membership.entries(for: self.video("b"), player: player).first?.isChecked == true)
    }

    @Test("History comes from this Mac, with Shorts apart and progress shown")
    func historyReadsLocally() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.recordWatch(GuestVideo(self.video("a")))
        harness.library.updateWatchPosition(videoId: "a", position: 150, duration: 600)
        harness.library.recordWatch(GuestVideo(self.video("s", isShort: true)))

        let feed = try await harness.client.getHistory(forceRefresh: true)

        #expect(feed.videos.map(\.videoId) == ["a"])
        #expect(feed.videos.first?.watchedPercent == 25)
        #expect(feed.shorts.map(\.videoId) == ["s"])
        #expect(harness.requestCount() == 0)
    }

    @Test("Reading History retries a placeholder's metadata")
    func historyRepairsPlaceholders() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.recordWatch(.placeholder(videoId: "guest-history-\(UUID().uuidString)"))

        _ = try await harness.client.getHistory(forceRefresh: true)

        for _ in 0 ..< 200 where harness.requestCount() == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.requestCount() > 0)
    }

    @Test("Subscribing to a channel the app has shown needs no request")
    func subscribingUsesHint() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberChannel(YouTubeChannel(channelId: "UC1", name: "One"))

        try await harness.client.setSubscribed(true, channelId: "UC1")
        #expect(try await harness.client.getSubscribedChannels().map(\.name) == ["One"])
        #expect(try await harness.client.getSubscriptionsFeed().videos.isEmpty)

        try await harness.client.setSubscribed(false, channelId: "UC1")
        #expect(try await harness.client.getSubscribedChannels().isEmpty)
        #expect(harness.requestCount() == 0)
    }

    @Test("Saving a playlist the app has shown needs no request")
    func savingPlaylistUsesHint() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberVideoPlaylist(YouTubePlaylist(playlistId: "PLmock", title: "Mix"))

        try await harness.client.setPlaylistSaved(true, playlistId: "VLPLmock")
        #expect(try await harness.client.getUserPlaylists().map(\.title) == ["Mix"])

        try await harness.client.setPlaylistSaved(false, playlistId: "PLmock")
        #expect(try await harness.client.getUserPlaylists().isEmpty)
        #expect(harness.requestCount() == 0)
    }

    @Test("A watch page shows the Guest's subscription and remembers what it shows")
    func watchPageIsAnnotated() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        let channel = YouTubeChannel(channelId: "UC1", name: "One")
        harness.library.subscribe(channel: channel)
        let page = YouTubeWatchPage(
            data: WatchNextData(
                videoTitle: "Opened",
                viewCountText: nil,
                publishedText: nil,
                channel: channel,
                related: [self.video("related")],
                isSubscribed: false
            ),
            askBootstrap: nil
        )

        let annotated = harness.client.guestAnnotated(page, videoId: "open")

        #expect(annotated.data.isSubscribed == true)
        #expect(harness.library.videoHint(videoId: "open")?.title == "Opened")
        #expect(harness.library.videoHint(videoId: "related") != nil)
    }

    @Test("A read-only library refuses changes instead of losing them at the next launch")
    func readOnlyLibraryRefusesChanges() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestYouTubeClientTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("not json".utf8).write(to: directory.appendingPathComponent("library.json"))
        let harness = await self.makeGuestHarness(store: GuestLibraryStore(directory: directory))
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberVideo(self.video("a"))
        harness.library.rememberChannel(YouTubeChannel(channelId: "UC1", name: "One"))

        await #expect(throws: YTMusicError.self) {
            try await harness.client.rateVideo(videoId: "a", rating: .like)
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.addToWatchLater(videoId: "a")
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.setSubscribed(true, channelId: "UC1")
        }
        #expect(harness.library.likedVideos.isEmpty)
        #expect(harness.library.channels.isEmpty)
    }

    @Test("A cancelled like doesn't land after the one that replaced it")
    func cancelledRatingIsNotStored() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberVideo(self.video("a"))
        let client = harness.client

        let rate = Task {
            try await client.rateVideo(videoId: "a", rating: .like)
        }
        rate.cancel()
        await #expect(throws: CancellationError.self) {
            try await rate.value
        }
        #expect(harness.library.likedVideos.isEmpty)
    }

    @Test("A local playlist ID never reaches YouTube after sign-in")
    func localPlaylistIdStaysLocalAfterSignIn() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.authService.completeLogin(sapisid: "REDACTED")
        #expect(!harness.authService.usesGuestLibrary)
        #expect(harness.client.guestVideoState(videoId: "a") == nil)
        let localId = GuestPlaylistID.make()

        await #expect(throws: YTMusicError.self) {
            _ = try await harness.client.getPlaylist(playlistId: "VL" + localId)
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.addToPlaylist(videoId: "a", playlistId: localId)
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.removeFromPlaylist(videoId: "a", playlistId: localId)
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.setPlaylistSaved(true, playlistId: localId)
        }
        #expect(harness.requestCount() == 0)
    }
}
