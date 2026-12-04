import Foundation
import Testing
@testable import Specto

/// While the Guest is active, `YTMusicClient` answers account methods from the
/// Guest library without touching the network (ADR-0069).
@Suite(.serialized, .tags(.api))
@MainActor
struct GuestLibraryClientTests {
    private struct Harness {
        let client: YTMusicClient
        let library: GuestLibrary
        let authService: AuthService
        let session: URLSession
        let server: MockServer

        func requestCount() -> Int {
            self.server.requestCount
        }
    }

    /// Answers 500 until a `next` response is set.
    private final class MockServer: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        private var nextResponse: Data?

        var requestCount: Int {
            self.lock.withLock { self.count }
        }

        func setNextResponse(_ data: Data?) {
            self.lock.withLock { self.nextResponse = data }
        }

        func respond(to request: URLRequest) throws -> (HTTPURLResponse, Data) {
            let body = self.lock.withLock {
                self.count += 1
                return request.url?.path.hasSuffix("/next") == true ? self.nextResponse : nil
            }
            guard let url = request.url,
                  let response = HTTPURLResponse(
                      url: url,
                      statusCode: body == nil ? 500 : 200,
                      httpVersion: nil,
                      headerFields: nil
                  )
            else { throw URLError(.badURL) }
            return (response, body ?? Data(#"{}"#.utf8))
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
        let resolver = YTMusicAPIKeyResolver(session: session, environment: { name in
            name == YTMusicAPIKeyResolver.environmentVariable ? "mock-token" : nil
        })
        let library = GuestLibrary(store: store)
        let client = YTMusicClient(
            authService: authService,
            webKitManager: webKitManager,
            session: session,
            apiKeyResolver: resolver,
            guestLibrary: library
        )
        return Harness(
            client: client,
            library: library,
            authService: authService,
            session: session,
            server: server
        )
    }

    private func song(_ id: String) -> Song {
        Song(id: id, title: "Song \(id)", artists: [Artist(id: "artist", name: "Artist")], videoId: id)
    }

    @Test("A signed-out session is the Guest")
    func signedOutIsGuest() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }

        #expect(harness.authService.usesGuestLibrary)
        #expect(harness.authService.hasLibrary)
        #expect(!harness.authService.hasPersonalAccount)
    }

    @Test("Liking a song the app has shown stores it without a request")
    func likingStoresLocally() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberSong(self.song("a"))

        try await harness.client.rateSong(videoId: "a", rating: .like)

        #expect(harness.requestCount() == 0)
        let liked = try await harness.client.getPlaylist(id: LikedMusicPlaylist.id)
        #expect(liked.detail.tracks.map(\.videoId) == ["a"])
        #expect(liked.detail.tracks.first?.title == "Song a")
        #expect(liked.continuationToken == nil)
        #expect(try await harness.client.getLikedSongs().songs.map(\.videoId) == ["a"])
        #expect(!harness.client.hasMoreLikedSongs)
    }

    @Test("Liking an unseen song keeps a placeholder when metadata can't load")
    func likingUnseenSongKeepsPlaceholder() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }

        try await harness.client.rateSong(videoId: "unseen", rating: .like)

        #expect(harness.library.likeStatus(videoId: "unseen") == .like)
        #expect(harness.library.likedSongs.first?.isGuestPlaceholder == true)
    }

    @Test("A placeholder gets its title when Liked Music is read online")
    func placeholderIsRepairedOnRead() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        let videoId = "guest-repair-\(UUID().uuidString)"

        try await harness.client.rateSong(videoId: videoId, rating: .like)
        #expect(harness.library.likedSongs.first?.isGuestPlaceholder == true)
        let offlineRequests = harness.requestCount()

        try harness.server.setNextResponse(Self.nextResponse(videoId: videoId, title: "Found Online"))
        _ = try await harness.client.getPlaylist(id: LikedMusicPlaylist.id)

        for _ in 0 ..< 200 where harness.library.likedSongs.first?.title != "Found Online" {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.library.likedSongs.first?.title == "Found Online")
        #expect(harness.requestCount() == offlineRequests + 1)
    }

    private static func nextResponse(videoId: String, title: String) throws -> Data {
        let panel: [String: Any] = [
            "videoId": videoId,
            "title": ["runs": [["text": title]]],
        ]
        let response: [String: Any] = [
            "contents": [
                "singleColumnMusicWatchNextResultsRenderer": [
                    "tabbedRenderer": [
                        "watchNextTabbedResultsRenderer": [
                            "tabs": [[
                                "tabRenderer": [
                                    "content": [
                                        "musicQueueRenderer": [
                                            "content": [
                                                "playlistPanelRenderer": [
                                                    "contents": [["playlistPanelVideoRenderer": panel]],
                                                ],
                                            ],
                                        ],
                                    ],
                                ],
                            ]],
                        ],
                    ],
                ],
            ],
        ]
        return try JSONSerialization.data(withJSONObject: response)
    }

    @Test("Playlists are created, filled, listed, and deleted locally")
    func playlistLifecycle() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberSongs([self.song("a"), self.song("b")])

        let id = try await harness.client.createPlaylist(
            title: "Road",
            description: nil,
            privacyStatus: .private,
            videoIds: ["a"]
        )
        try await harness.client.addSongToPlaylist(videoId: "b", playlistId: id)

        let options = try await harness.client.getAddToPlaylistOptions(videoId: "b")
        #expect(options.options.map(\.playlistId) == [id])
        #expect(options.options.first?.isSelected == true)

        let response = try await harness.client.getPlaylist(id: id)
        #expect(response.detail.title == "Road")
        #expect(response.detail.canDelete)
        #expect(response.detail.tracks.map(\.videoId) == ["a", "b"])
        let setVideoId = try #require(response.detail.tracks.last?.playlistSetVideoId)

        try await harness.client.removeSongFromPlaylist(videoId: "b", setVideoId: setVideoId, playlistId: id)
        #expect(try await harness.client.getPlaylistAllTracks(playlistId: id).map(\.videoId) == ["a"])

        let library = try await harness.client.getLibraryContent()
        #expect(library.playlists.map(\.id) == [LikedMusicPlaylist.id, id])
        #expect(library.accountScope == FavoritesManager.guestScopeID)

        try await harness.client.deletePlaylist(playlistId: id)
        await #expect(throws: YTMusicError.self) {
            _ = try await harness.client.getPlaylist(id: id)
        }
        #expect(harness.requestCount() == 0)
    }

    @Test("Albums, playlists, artists and podcasts seen in the app save without a request")
    func savedItemsUseHints() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        let album = Album(id: "MPREmock", title: "Album", artists: nil, thumbnailURL: nil, year: "2026", trackCount: 9)
        harness.library.rememberAlbum(album, targetPlaylistId: "OLAKmock")
        harness.library.rememberPlaylist(Playlist(
            id: "PLmock",
            title: "Mix",
            description: nil,
            thumbnailURL: nil,
            trackCount: 3
        ))
        harness.library.rememberArtist(Artist(id: "artist-browse", name: "Artist"), channelId: "UCmock")
        harness.library.rememberPodcast(PodcastShow(
            id: "MPSPPmock",
            title: "Show",
            author: nil,
            description: nil,
            thumbnailURL: nil,
            episodeCount: nil
        ))

        try await harness.client.subscribeToPlaylist(playlistId: "OLAKmock")
        try await harness.client.subscribeToPlaylist(playlistId: "PLmock")
        try await harness.client.subscribeToArtist(channelId: "UCmock")
        try await harness.client.subscribeToPodcast(showId: "MPSPPmock")

        let content = try await harness.client.getLibraryContent()
        #expect(content.albums.map(\.id) == ["MPREmock"])
        #expect(content.albums.first?.libraryTargetId == "OLAKmock")
        #expect(content.playlists.map(\.id).contains("PLmock"))
        #expect(content.artists.map(\.id) == ["UCmock"])
        #expect(content.podcastShows.map(\.id) == ["MPSPPmock"])

        try await harness.client.unsubscribeFromPlaylist(playlistId: "OLAKmock")
        try await harness.client.unsubscribeFromArtist(channelId: "UCmock")
        try await harness.client.unsubscribeFromPodcast(showId: "MPSPPmock")
        let emptied = try await harness.client.getLibraryContent()
        #expect(emptied.albums.isEmpty)
        #expect(emptied.artists.isEmpty)
        #expect(emptied.podcastShows.isEmpty)
        #expect(harness.requestCount() == 0)
    }

    @Test("History reads from the Guest library")
    func historyReadsLocally() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.recordPlay(self.song("a"))

        let history = try await harness.client.getHistory()
        #expect(history.sections.first?.items.compactMap(\.videoId) == ["a"])
        #expect(try await harness.client.getHistoryContinuation() == nil)
        #expect(!harness.client.hasMoreHistorySections)
        #expect(harness.requestCount() == 0)
    }

    @Test("History groups by day for a week, then by month, one row per song per group")
    func historyGrouping() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12)))
        func entry(_ id: String, daysAgo: Int) -> GuestHistoryEntry {
            GuestHistoryEntry(
                id: UUID().uuidString,
                song: self.song(id),
                playedAt: now.addingTimeInterval(TimeInterval(-daysAgo * 86400))
            )
        }
        let entries = [
            entry("a", daysAgo: 0),
            entry("b", daysAgo: 0),
            entry("a", daysAgo: 0),
            entry("c", daysAgo: 1),
            entry("d", daysAgo: 20),
            entry("e", daysAgo: 25),
        ]

        let sections = YTMusicClient.guestHistorySections(entries, calendar: calendar, now: now)

        #expect(sections.map { $0.items.compactMap(\.videoId) } == [["a", "b"], ["c"], ["d", "e"]])
        #expect(Set(sections.map(\.id)).count == 3)
    }

    @Test("History headings capitalize only where a sentence would")
    func historyHeadingsUseSentenceCase() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try #require(TimeZone(identifier: "UTC"))
        let now = try #require(calendar.date(from: DateComponents(year: 2026, month: 12, day: 3, hour: 12)))
        let entry = GuestHistoryEntry(
            id: UUID().uuidString,
            song: self.song("a"),
            playedAt: now.addingTimeInterval(-40 * 86400)
        )

        let sections = YTMusicClient.guestHistorySections(
            [entry],
            calendar: calendar,
            now: now,
            locale: Locale(identifier: "es")
        )

        #expect(sections.map(\.title) == ["Octubre de 2026"])
    }

    @Test("A VL browse ID saves the album the app showed")
    func browsePrefixedAlbumUsesHint() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        let album = Album(id: "MPREmock", title: "Album", artists: nil, thumbnailURL: nil, year: "2026", trackCount: 9)
        harness.library.rememberAlbum(album, targetPlaylistId: "OLAKmock")

        try await harness.client.subscribeToPlaylist(playlistId: "VLOLAKmock")
        let content = try await harness.client.getLibraryContent()
        #expect(content.albums.map(\.id) == ["MPREmock"])
        #expect(!content.playlists.map(\.id).contains("VLOLAKmock"))

        try await harness.client.unsubscribeFromPlaylist(playlistId: "VLOLAKmock")
        #expect(try await harness.client.getLibraryContent().albums.isEmpty)
        #expect(harness.requestCount() == 0)
    }

    @Test("A read-only library refuses changes instead of losing them at the next launch")
    func readOnlyLibraryRefusesChanges() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryClientTests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = Data("not json".utf8)
        let libraryURL = directory.appendingPathComponent("library.json")
        try damaged.write(to: libraryURL)
        let harness = await self.makeGuestHarness(store: GuestLibraryStore(directory: directory))
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberSong(self.song("a"))

        await #expect(throws: YTMusicError.self) {
            _ = try await harness.client.createPlaylist(
                title: "Road",
                description: nil,
                privacyStatus: .private,
                videoIds: ["a"]
            )
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.rateSong(videoId: "a", rating: .like)
        }

        #expect(harness.library.playlists.isEmpty)
        #expect(harness.library.likedSongs.isEmpty)
        harness.library.flush()
        #expect(try Data(contentsOf: libraryURL) == damaged)
    }

    @Test("A cancelled save leaves no playlist and no like behind")
    func cancelledChangesAreNotStored() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.library.rememberSong(self.song("a"))
        let client = harness.client

        let create = Task {
            try await client.createPlaylist(title: "Road", description: nil, privacyStatus: .private, videoIds: ["a"])
        }
        create.cancel()
        await #expect(throws: CancellationError.self) {
            _ = try await create.value
        }

        let rate = Task {
            try await client.rateSong(videoId: "a", rating: .like)
        }
        rate.cancel()
        await #expect(throws: CancellationError.self) {
            try await rate.value
        }

        #expect(harness.library.playlists.isEmpty)
        #expect(harness.library.likedSongs.isEmpty)
    }

    @Test("Adding to a playlist deleted while the song loads reports a failure")
    func addToDeletedPlaylistFails() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        let id = try await harness.client.createPlaylist(
            title: "Road",
            description: nil,
            privacyStatus: .private,
            videoIds: []
        )
        let client = harness.client
        let videoId = "guest-unseen-\(UUID().uuidString)"
        let requestsBefore = harness.requestCount()

        // The unseen song's lookup suspends the add; the delete lands meanwhile.
        let add = Task {
            try await client.addSongToPlaylist(videoId: videoId, playlistId: id)
        }
        for _ in 0 ..< 200 where harness.requestCount() == requestsBefore {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(harness.requestCount() > requestsBefore)
        try await harness.client.deletePlaylist(playlistId: id)

        await #expect(throws: YTMusicError.self) {
            try await add.value
        }
        #expect(harness.library.playlists.isEmpty)
    }

    @Test("A local playlist ID never reaches YouTube after sign-in")
    func localPlaylistIdStaysLocalAfterSignIn() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        harness.authService.completeLogin(sapisid: "REDACTED")
        #expect(!harness.authService.usesGuestLibrary)
        let localId = GuestPlaylistID.make()

        await #expect(throws: YTMusicError.self) {
            _ = try await harness.client.getPlaylist(id: localId)
        }
        await #expect(throws: YTMusicError.self) {
            _ = try await harness.client.getPlaylistAllTracks(playlistId: "VL" + localId)
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.addSongToPlaylist(videoId: "a", playlistId: localId)
        }
        await #expect(throws: YTMusicError.self) {
            try await harness.client.deletePlaylist(playlistId: localId)
        }
        #expect(harness.requestCount() == 0)
    }

    @Test("Placeholder repair stops once a Google account signs in")
    func repairStopsAfterSignIn() async throws {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }
        let videoId = "guest-repair-\(UUID().uuidString)"
        try await harness.client.rateSong(videoId: videoId, rating: .like)
        let requestsBefore = harness.requestCount()
        try harness.server.setNextResponse(Self.nextResponse(videoId: videoId, title: "Found Online"))

        // The read schedules a repair; signing in comes before it runs.
        _ = harness.client.guestLikedSongsResponse()
        harness.authService.completeLogin(sapisid: "REDACTED")
        try await Task.sleep(for: .milliseconds(200))

        #expect(harness.requestCount() == requestsBefore)
        #expect(harness.library.likedSongs.first?.isGuestPlaceholder == true)
    }

    @Test("Saving a song with server tokens still needs a Google account")
    func songLibraryNeedsGoogle() async {
        let harness = await self.makeGuestHarness()
        defer { MockURLProtocol.reset(session: harness.session) }

        await #expect(throws: YTMusicError.self) {
            try await harness.client.editSongLibraryStatus(feedbackTokens: ["mock-token"])
        }
        #expect(harness.requestCount() == 0)
    }
}
