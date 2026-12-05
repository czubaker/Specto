import Foundation
import Testing
@testable import Specto

/// Copying a Google account's library into the Guest and sending the Guest's
/// to the account (ADR-0072). Nothing here reaches Google: the clients are
/// mocks.
@Suite(.serialized, .tags(.service))
@MainActor
struct GuestLibraryGoogleTransferTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    /// Settable from the mocks' `@Sendable` hooks.
    @MainActor
    private final class Flag {
        var value = true
    }

    /// The account scope a test's view model sees.
    @MainActor
    private final class Scope {
        var id: String?

        init(_ id: String?) {
            self.id = id
        }
    }

    /// A ledger in its own defaults suite, removed when the test ends.
    private func makeLedger() throws -> (GuestPlaylistLedger, cleanup: () -> Void) {
        let suiteName = "GuestPlaylistLedgerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return (GuestPlaylistLedger(defaults: defaults), { defaults.removePersistentDomain(forName: suiteName) })
    }

    private func song(_ id: String, likeStatus: LikeStatus? = nil) -> Song {
        Song(id: id, title: "Song \(id)", artists: [Artist(id: "UCartist-\(id)", name: "Artist \(id)")], videoId: id, likeStatus: likeStatus)
    }

    private func video(_ id: String) -> YouTubeVideo {
        YouTubeVideo(videoId: id, title: "Video \(id)", channelName: "Channel")
    }

    private func playlist(_ id: String, canDelete: Bool) -> Playlist {
        Playlist(id: id, title: "Playlist \(id)", description: "About \(id)", thumbnailURL: nil, trackCount: nil, canDelete: canDelete)
    }

    // MARK: - Copy from Google

    @Test("Copying reads likes, own and saved playlists, subscriptions, and YouTube lists")
    func copyReadsTheLibrary() async throws {
        let music = MockYTMusicClient()
        music.likedSongs = [self.song("a", likeStatus: .like), self.song("b", likeStatus: .like)]
        music.likedSongsContinuationSongs = [[self.song("c", likeStatus: .like), self.song("a", likeStatus: .like)]]
        music.libraryPlaylists = [
            self.playlist("LM", canDelete: false),
            self.playlist("PLown", canDelete: true),
            self.playlist("VLPLsaved", canDelete: false),
        ]
        music.playlistAllTracks["PLown"] = [self.song("d")]
        music.libraryArtists = [Artist(id: "UCartist000000000000000a", name: "Artist")]
        music.libraryPodcastShows = [TestFixtures.makePodcastShow(id: "MPSPPLshow")]
        let youtube = MockYouTubeClient()
        youtube.subscribedChannels = [YouTubeChannel(channelId: "UCchannel", name: "Channel")]
        youtube.playlistDetailsByID = [
            "LL": YouTubePlaylistDetail(playlist: YouTubePlaylist(playlistId: "LL", title: "Liked"), videos: [self.video("v1")]),
            "WL": YouTubePlaylistDetail(playlist: YouTubePlaylist(playlistId: "WL", title: "Watch Later"), videos: [self.video("v2")]),
            "PLvideos": YouTubePlaylistDetail(playlist: YouTubePlaylist(playlistId: "PLvideos", title: "Mine"), videos: [self.video("v3")]),
            "PLother": YouTubePlaylistDetail(
                playlist: YouTubePlaylist(playlistId: "PLother", title: "Theirs"),
                videos: [self.video("v4")],
                isSavedToLibrary: true
            ),
        ]
        youtube.userPlaylists = [
            YouTubePlaylist(playlistId: "WL", title: "Watch Later"),
            // Already read from YouTube Music.
            YouTubePlaylist(playlistId: "PLown", title: "Playlist PLown"),
            YouTubePlaylist(playlistId: "PLvideos", title: "Mine"),
            YouTubePlaylist(playlistId: "PLother", title: "Theirs"),
        ]
        let copier = GoogleLibraryCopier(musicClient: music, videoClient: youtube, isCurrent: { true }, now: { self.day })

        let result = try await copier.copy()
        let library = result.library

        #expect(result.failures == 0)
        #expect(library.likedSongs.map(\.song.videoId) == ["a", "b", "c"])
        #expect(library.likedSongs.allSatisfy { $0.song.likeStatus == nil })
        #expect(library.likedSongs[0].likedAt > library.likedSongs[1].likedAt)
        #expect(library.playlists.map(\.id) == [GuestPlaylistID.prefix + "google-PLown"])
        #expect(library.playlists.first?.entries.map(\.song.videoId) == ["d"])
        #expect(library.playlists.first?.description == "About PLown")
        #expect(library.savedPlaylists.map(\.id) == ["VLPLsaved"])
        #expect(library.artists.map(\.id) == ["UCartist000000000000000a"])
        #expect(library.podcastShows.map(\.id) == ["MPSPPLshow"])
        #expect(library.channels.map(\.channelId) == ["UCchannel"])
        #expect(library.likedVideos.map(\.video.videoId) == ["v1"])
        #expect(library.watchLater.map(\.video.videoId) == ["v2"])
        #expect(library.videoPlaylists.map(\.id) == [GuestPlaylistID.prefix + "google-PLvideos"])
        #expect(library.videoPlaylists.first?.entries.map(\.video.videoId) == ["v3"])
        #expect(library.savedVideoPlaylists.map(\.playlistId) == ["PLother"])
        #expect(!youtube.requestedPlaylistIDs.contains("PLown"))
        // Only reads.
        #expect(music.rateSongVideoIds.isEmpty)
        #expect(music.createPlaylistCalls.isEmpty)
        #expect(youtube.ratedVideos.isEmpty)
    }

    @Test("A playlist that can't be read is counted and the rest is copied")
    func copyCountsFailures() async throws {
        let music = MockYTMusicClient()
        music.likedSongs = [self.song("a")]
        // No tracks for it, so reading it fails.
        music.libraryPlaylists = [self.playlist("PLbroken", canDelete: true)]
        let copier = GoogleLibraryCopier(musicClient: music, videoClient: MockYouTubeClient(), isCurrent: { true }, now: { self.day })

        let result = try await copier.copy()

        #expect(result.failures == 1)
        #expect(result.library.likedSongs.map(\.song.videoId) == ["a"])
        #expect(result.library.playlists.isEmpty)
    }

    @Test("Copying stops once the account changes")
    func copyStopsWhenTheAccountChanges() async {
        let music = MockYTMusicClient()
        music.likedSongs = [self.song("a")]
        let youtube = MockYouTubeClient()
        var reads = 0
        music.onGetLibraryContent = { reads += 1 }
        var isCurrent = true
        let copier = GoogleLibraryCopier(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { isCurrent },
            now: { self.day },
            progress: { _ in isCurrent = false }
        )

        await #expect(throws: CancellationError.self) {
            _ = try await copier.copy()
        }
        #expect(reads == 0)
    }

    @Test("An expired session ends the copy")
    func copyEndsOnExpiredSession() async {
        let music = MockYTMusicClient()
        music.shouldThrowError = YTMusicError.authExpired
        let copier = GoogleLibraryCopier(musicClient: music, videoClient: MockYouTubeClient(), isCurrent: { true }, now: { self.day })

        await #expect(throws: YTMusicError.self) {
            _ = try await copier.copy()
        }
    }

    // MARK: - Plan

    private func guestLibrary() -> GuestLibrarySnapshot {
        var library = GuestLibrarySnapshot()
        library.likedSongs = [
            GuestLikedSong(song: self.song("new"), likedAt: self.day),
            GuestLikedSong(song: self.song("old"), likedAt: self.day.addingTimeInterval(-60)),
        ]
        library.dislikedVideoIds = ["disliked"]
        library.playlists = [GuestPlaylist(
            id: GuestPlaylistID.make(),
            title: "Road Trip",
            description: "Songs",
            createdAt: self.day,
            updatedAt: self.day,
            entries: [GuestPlaylist.Entry(id: "e1", song: self.song("old"), addedAt: self.day)]
        )]
        library.savedPlaylists = [Playlist(id: "VLPLsaved", title: "Saved", description: nil, thumbnailURL: nil, trackCount: nil)]
        library.savedAlbums = [
            Album(id: "MPREb_one", title: "One", artists: nil, thumbnailURL: nil, year: nil, trackCount: nil, libraryTargetId: "OLAK5uy_one"),
            Album(id: "MPREb_none", title: "No target", artists: nil, thumbnailURL: nil, year: nil, trackCount: nil),
        ]
        library.artists = [Artist(id: "UCartist000000000000000a", name: "Artist")]
        library.podcastShows = [TestFixtures.makePodcastShow(id: "MPSPPLshow")]
        library.likedVideos = [
            GuestVideoEntry(video: GuestVideo(self.video("old")), addedAt: self.day),
            GuestVideoEntry(video: GuestVideo(self.video("v1")), addedAt: self.day),
        ]
        library.watchLater = [GuestVideoEntry(video: GuestVideo(self.video("v2")), addedAt: self.day)]
        library.channels = [
            GuestChannel(YouTubeChannel(channelId: "UCartist000000000000000a", name: "Artist"), subscribedAt: self.day),
            GuestChannel(YouTubeChannel(channelId: "UCchannel", name: "Channel"), subscribedAt: self.day),
        ]
        library.videoPlaylists = [GuestVideoPlaylist(
            id: GuestPlaylistID.make(),
            title: "Watch Again",
            createdAt: self.day,
            updatedAt: self.day,
            entries: [GuestVideoPlaylist.Entry(id: "e2", video: GuestVideo(self.video("v3")), addedAt: self.day)]
        )]
        library.savedVideoPlaylists = [
            GuestSavedVideoPlaylist(YouTubePlaylist(playlistId: "PLsaved", title: "Saved again"), savedAt: self.day),
            GuestSavedVideoPlaylist(YouTubePlaylist(playlistId: "PLtheirs", title: "Theirs"), savedAt: self.day),
        ]
        return library
    }

    @Test("The plan sends likes oldest first, each thing once, and leaves dislikes and history")
    func planContents() throws {
        let library = self.guestLibrary()
        let plan = GuestLibraryUploadPlan(library: library)
        let roadTrip = try #require(library.playlists.first?.id)
        let watchAgain = try #require(library.videoPlaylists.first?.id)

        #expect(plan.items == [
            .likeSong(videoId: "old"),
            .likeSong(videoId: "new"),
            .createPlaylist(guestPlaylistId: roadTrip, title: "Road Trip", description: "Songs", videoIds: ["old"]),
            .savePlaylist(playlistId: "VLPLsaved"),
            .savePlaylist(playlistId: "OLAK5uy_one"),
            .subscribeToArtist(channelId: "UCartist000000000000000a"),
            .subscribeToPodcast(showId: "MPSPPLshow"),
            .likeVideo(videoId: "v1"),
            .addToWatchLater(videoId: "v2"),
            .subscribeToChannel(channelId: "UCchannel"),
            .createPlaylist(guestPlaylistId: watchAgain, title: "Watch Again", description: nil, videoIds: ["v3"]),
            .saveVideoPlaylist(playlistId: "PLtheirs"),
        ])
        #expect(plan.counts == GuestLibraryCounts(
            likedSongs: 2,
            playlists: 4,
            albums: 1,
            artists: 1,
            podcasts: 1,
            likedVideos: 1,
            watchLater: 1,
            channels: 1
        ))
        #expect(!plan.items.contains(.likeSong(videoId: "disliked")))
    }

    @Test("Own playlists the account already has aren't created again")
    func planSkipsKnownPlaylists() throws {
        let library = self.guestLibrary()
        let roadTrip = try #require(library.playlists.first?.id)

        let plan = GuestLibraryUploadPlan(library: library, skippingPlaylists: [roadTrip])

        let created = plan.items.compactMap { item -> String? in
            guard case let .createPlaylist(_, title, _, _) = item else { return nil }
            return title
        }
        #expect(created == ["Watch Again"])
        #expect(plan.counts.playlists == 3)
    }

    @Test("The ledger keeps each account's playlists apart")
    func ledgerKeepsAccountsApart() throws {
        let (ledger, cleanup) = try self.makeLedger()
        defer { cleanup() }

        ledger.record(["specto-local:one", "specto-local:two"], onAccount: "scope-a")
        ledger.record(["specto-local:two", "specto-local:three"], onAccount: "scope-a")
        ledger.record(["specto-local:four"], onAccount: "scope-b")

        #expect(ledger.playlistIDs(onAccount: "scope-a") == ["specto-local:one", "specto-local:two", "specto-local:three"])
        #expect(ledger.playlistIDs(onAccount: "scope-b") == ["specto-local:four"])
        #expect(ledger.playlistIDs(onAccount: "scope-c").isEmpty)
    }

    // MARK: - Sending

    @Test("Sending calls each client once per item")
    func sendCallsTheClients() async {
        let music = MockYTMusicClient()
        let youtube = MockYouTubeClient()
        var progress: [Int] = []
        var created: [String] = []
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { true },
            pause: .zero,
            progress: { progress.append($0) },
            playlistCreated: { created.append($0) }
        )
        let library = self.guestLibrary()
        let plan = GuestLibraryUploadPlan(library: library)

        let result = await uploader.send(plan)

        #expect(result == GuestLibraryUploader.Result(sent: plan.items.count, failed: 0, outcome: .finished))
        #expect(progress == Array(1 ... plan.items.count))
        #expect(music.rateSongVideoIds == ["old", "new"])
        #expect(music.rateSongRatings == [.like, .like])
        #expect(music.createPlaylistCalls.map(\.title) == ["Road Trip", "Watch Again"])
        #expect(music.createPlaylistCalls.allSatisfy { $0.privacyStatus == .private })
        #expect(music.createPlaylistCalls.map(\.videoIds) == [["old"], ["v3"]])
        #expect(created == library.playlists.map(\.id) + library.videoPlaylists.map(\.id))
        #expect(music.subscribeToPlaylistIds == ["VLPLsaved", "OLAK5uy_one"])
        #expect(music.subscribeToArtistIds == ["UCartist000000000000000a"])
        #expect(music.libraryPodcastShows.map(\.id) == ["MPSPPLshow"])
        #expect(youtube.ratedVideos.map(\.videoId) == ["v1"])
        #expect(youtube.watchLaterAdds == ["v2"])
        #expect(youtube.subscriptionChanges.map(\.channelId) == ["UCchannel"])
        #expect(youtube.playlistSaveChanges.map(\.playlistId) == ["PLtheirs"])
    }

    @Test("A failed item is counted and the rest go on; an expired session stops")
    func sendFailures() async {
        let music = MockYTMusicClient()
        music.rateSongErrors = [YTMusicError.networkError(underlying: URLError(.timedOut)), nil, YTMusicError.authExpired]
        var library = GuestLibrarySnapshot()
        library.likedSongs = ["a", "b", "c", "d"].map { GuestLikedSong(song: self.song($0), likedAt: self.day) }
        let uploader = GuestLibraryUploader(musicClient: music, videoClient: MockYouTubeClient(), isCurrent: { true }, pause: .zero)

        let result = await uploader.send(GuestLibraryUploadPlan(library: library))

        #expect(result == GuestLibraryUploader.Result(sent: 1, failed: 1, outcome: .signInRequired))
        #expect(music.rateSongVideoIds.count == 3)
    }

    @Test("Sending stops once the account changes")
    func sendStopsWhenTheAccountChanges() async {
        let music = MockYTMusicClient()
        let isCurrent = Flag()
        music.beforeRateSongReturn = { @MainActor _, _ in isCurrent.value = false }
        var library = GuestLibrarySnapshot()
        library.likedSongs = ["a", "b"].map { GuestLikedSong(song: self.song($0), likedAt: self.day) }
        let uploader = GuestLibraryUploader(musicClient: music, videoClient: MockYouTubeClient(), isCurrent: { isCurrent.value }, pause: .zero)

        let result = await uploader.send(GuestLibraryUploadPlan(library: library))

        // The request that was under way went out; the next one doesn't.
        #expect(result == GuestLibraryUploader.Result(sent: 1, failed: 0, outcome: .stopped))
        #expect(music.rateSongVideoIds.count == 1)
    }

    @Test("Sending stops once an account boundary begins")
    func sendStopsAtAnAccountBoundary() async {
        let music = MockYTMusicClient()
        let boundary = LibraryMutationActions.currentAccountBoundaryGeneration
        music.beforeRateSongReturn = { @MainActor _, _ in
            LibraryMutationActions.beginAccountBoundary()
            LibraryMutationActions.endAccountBoundary()
        }
        var library = GuestLibrarySnapshot()
        library.likedSongs = ["a", "b"].map { GuestLikedSong(song: self.song($0), likedAt: self.day) }
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: MockYouTubeClient(),
            isCurrent: { LibraryMutationActions.isAccountBoundaryCurrent(boundary) },
            pause: .zero
        )

        let result = await uploader.send(GuestLibraryUploadPlan(library: library))
        await LibraryMutationActions.awaitAccountBoundaryDrain()

        #expect(result.outcome == .stopped)
        #expect(music.rateSongVideoIds.count == 1)
    }

    // MARK: - View model

    private func signedInAuthService() async throws -> AuthService {
        let webKitManager = WebKitManager.makeTestInstance()
        let authCookie = try #require(HTTPCookie(properties: [
            .name: "__Secure-3PAPISID",
            .value: "mock-token",
            .domain: ".youtube.com",
            .path: "/",
        ]))
        await webKitManager.dataStore.httpCookieStore.setCookie(authCookie)
        let authService = AuthService(webKitManager: webKitManager)
        authService.completeLogin(sapisid: "mock-token")
        return authService
    }

    @Test("Nothing is sent to Google until the transfer is confirmed")
    func sendingNeedsConfirmation() async throws {
        let authService = try await self.signedInAuthService()
        let guestLibrary = GuestLibrary(store: GuestLibraryStore(directory: nil))
        guestLibrary.replace(library: self.guestLibrary(), history: GuestHistorySnapshot())
        let music = MockYTMusicClient()
        let youtube = MockYouTubeClient()
        let model = LibraryTransferViewModel(
            guestLibrary: guestLibrary,
            authService: authService,
            musicClient: music,
            videoClient: youtube,
            takeoutDestination: .music,
            uploadPause: .zero
        )

        model.prepareUpload()
        #expect(model.pendingUpload?.items.count == 12)
        #expect(music.rateSongVideoIds.isEmpty)
        #expect(youtube.ratedVideos.isEmpty)

        model.cancelUpload()
        model.confirmUpload()
        await model.waitUntilIdle()
        #expect(music.rateSongVideoIds.isEmpty)
        #expect(model.outcome == nil)

        model.prepareUpload()
        model.confirmUpload()
        await model.waitUntilIdle()
        #expect(music.rateSongVideoIds == ["old", "new"])
        #expect(model.outcome == .sent(GuestLibraryUploader.Result(sent: 12, failed: 0, outcome: .finished)))
        // The Guest keeps its library.
        #expect(guestLibrary.snapshot.likedSongs.count == 2)
    }

    @Test("Sending again doesn't create a playlist twice on the same account")
    func sendingAgainSkipsCreatedPlaylists() async throws {
        let authService = try await self.signedInAuthService()
        let guestLibrary = GuestLibrary(store: GuestLibraryStore(directory: nil))
        guestLibrary.replace(library: self.guestLibrary(), history: GuestHistorySnapshot())
        let music = MockYTMusicClient()
        let (ledger, cleanup) = try self.makeLedger()
        defer { cleanup() }
        let scope = Scope("scope-a")
        let model = LibraryTransferViewModel(
            guestLibrary: guestLibrary,
            authService: authService,
            musicClient: music,
            videoClient: MockYouTubeClient(),
            takeoutDestination: .music,
            accountScopeID: { scope.id },
            ledger: ledger,
            uploadPause: .zero
        )

        model.prepareUpload()
        model.confirmUpload()
        await model.waitUntilIdle()
        #expect(music.createPlaylistCalls.count == 2)

        model.prepareUpload()
        #expect(model.pendingUpload?.items.contains {
            if case .createPlaylist = $0 {
                true
            } else {
                false
            }
        } == false)
        model.confirmUpload()
        await model.waitUntilIdle()
        #expect(music.createPlaylistCalls.count == 2)

        // Another account doesn't have them yet.
        scope.id = "scope-b"
        model.prepareUpload()
        #expect(model.pendingUpload?.counts.playlists == 4)
        model.cancelUpload()
    }

    @Test("Playlists copied from an account aren't sent back to it")
    func copiedPlaylistsArentSentBack() async throws {
        let authService = try await self.signedInAuthService()
        let guestLibrary = GuestLibrary(store: GuestLibraryStore(directory: nil))
        let music = MockYTMusicClient()
        music.libraryPlaylists = [self.playlist("PLown", canDelete: true)]
        music.playlistAllTracks["PLown"] = [self.song("d")]
        let (ledger, cleanup) = try self.makeLedger()
        defer { cleanup() }
        let scope = Scope("scope-a")
        let model = LibraryTransferViewModel(
            guestLibrary: guestLibrary,
            authService: authService,
            musicClient: music,
            videoClient: MockYouTubeClient(),
            takeoutDestination: .music,
            accountScopeID: { scope.id },
            ledger: ledger,
            uploadPause: .zero
        )

        model.copyFromGoogle()
        await model.waitUntilIdle()
        #expect(guestLibrary.snapshot.playlists.map(\.id) == [GuestPlaylistID.prefix + "google-PLown"])

        model.prepareUpload()
        #expect(model.pendingUpload == nil)
        #expect(model.outcome == .failed(.nothingToSend))

        scope.id = "scope-b"
        model.prepareUpload()
        #expect(model.pendingUpload?.counts.playlists == 1)
        model.cancelUpload()
    }

    @Test("Without a Google account, nothing can be copied or sent")
    func guestCannotSendOrCopy() async {
        let webKitManager = WebKitManager.makeTestInstance()
        let authService = AuthService(webKitManager: webKitManager)
        await authService.checkLoginStatus()
        let guestLibrary = GuestLibrary(store: GuestLibraryStore(directory: nil))
        guestLibrary.replace(library: self.guestLibrary(), history: GuestHistorySnapshot())
        let music = MockYTMusicClient()
        let model = LibraryTransferViewModel(
            guestLibrary: guestLibrary,
            authService: authService,
            musicClient: music,
            videoClient: MockYouTubeClient(),
            takeoutDestination: .music,
            uploadPause: .zero
        )

        #expect(!model.hasGoogleAccount)
        #expect(!model.canSendToGoogle)
        model.prepareUpload()
        model.copyFromGoogle()
        await model.waitUntilIdle()

        #expect(model.pendingUpload == nil)
        #expect(!music.getLikedSongsCalled)
    }

    @Test("Copying from Google adds the account's library to the Guest's")
    func copyMergesIntoTheGuest() async throws {
        let authService = try await self.signedInAuthService()
        let guestLibrary = GuestLibrary(store: GuestLibraryStore(directory: nil))
        guestLibrary.setRating(.like, song: self.song("mine"))
        let music = MockYTMusicClient()
        music.likedSongs = [self.song("a"), self.song("mine")]
        let model = LibraryTransferViewModel(
            guestLibrary: guestLibrary,
            authService: authService,
            musicClient: music,
            videoClient: MockYouTubeClient(),
            takeoutDestination: .music
        )

        model.copyFromGoogle()
        await model.waitUntilIdle()

        #expect(model.outcome == .added(GuestLibraryCounts(likedSongs: 1), failures: 0, hasHTMLHistory: false))
        #expect(Set(guestLibrary.snapshot.likedSongs.map(\.song.videoId)) == ["a", "mine"])
        #expect(model.guestCounts.likedSongs == 2)
    }

    @Test("A library file exported by one Guest imports into another")
    func exportThenImport() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("library.json")
        let authService = AuthService(webKitManager: WebKitManager.makeTestInstance())
        let source = GuestLibrary(store: GuestLibraryStore(directory: nil))
        source.replace(library: self.guestLibrary(), history: GuestHistorySnapshot())
        let target = GuestLibrary(store: GuestLibraryStore(directory: nil))
        func model(_ library: GuestLibrary) -> LibraryTransferViewModel {
            LibraryTransferViewModel(
                guestLibrary: library,
                authService: authService,
                musicClient: MockYTMusicClient(),
                videoClient: MockYouTubeClient(),
                takeoutDestination: .music,
                now: { self.day }
            )
        }

        let exporter = model(source)
        exporter.exportLibrary(to: url)
        let importer = model(target)
        importer.importLibrary(from: url)

        #expect(exporter.outcome == .exported)
        #expect(target.snapshot == source.snapshot)
        if case let .added(counts, _, _) = importer.outcome {
            #expect(counts == GuestLibraryCounts(library: source.snapshot))
        } else {
            Issue.record("Expected an import, got \(String(describing: importer.outcome))")
        }

        try Data(#"{"format":"something-else"}"#.utf8).write(to: url)
        importer.importLibrary(from: url)
        #expect(importer.outcome == .failed(.notALibraryFile))
    }
}
