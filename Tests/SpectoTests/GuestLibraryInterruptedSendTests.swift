import Foundation
import Testing
@testable import Specto

// MARK: - GuestLibraryInterruptedSendTests

/// Sending the Guest's library to a Google account when a request is cut
/// short: a create whose outcome is unknown, Stop or an account change
/// during a create, and a session that expires mid-transfer (ADR-0072).
/// The clients are mocks; nothing here reaches Google.
@Suite(.serialized, .tags(.service))
@MainActor
struct GuestLibraryInterruptedSendTests {
    private let day = Date(timeIntervalSince1970: 1_700_000_000)

    /// Settable from the mocks' `@Sendable` hooks.
    @MainActor
    private final class Flag {
        var value = false
    }

    private func song(_ id: String) -> Song {
        Song(id: id, title: "Song \(id)", artists: [Artist(id: "UCartist-\(id)", name: "Artist \(id)")], videoId: id)
    }

    /// A ledger in its own defaults suite, removed when the test ends.
    private func makeLedger() throws -> (GuestPlaylistLedger, cleanup: () -> Void) {
        let suiteName = "GuestPlaylistLedgerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        return (GuestPlaylistLedger(defaults: defaults), { defaults.removePersistentDomain(forName: suiteName) })
    }

    /// A sender wired to `ledger` the way the transfer sheet wires it.
    private func uploader(music: MockYTMusicClient, youtube: MockYouTubeClient, ledger: GuestPlaylistLedger) -> GuestLibraryUploader {
        GuestLibraryUploader(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { true },
            pause: .zero,
            playlistCreated: { ledger.record([$0], onAccount: "scope-a") },
            playlistSending: { ledger.markPending($0, onAccount: "scope-a") },
            playlistRefused: { ledger.clearPending($0, onAccount: "scope-a") }
        )
    }

    /// One own playlist, sent first, and one liked video after it.
    private func roadTripLibrary() -> GuestLibrarySnapshot {
        var library = GuestLibrarySnapshot()
        library.playlists = [GuestPlaylist(
            id: GuestPlaylistID.prefix + "road",
            title: "Road Trip",
            description: nil,
            createdAt: self.day,
            updatedAt: self.day,
            entries: [GuestPlaylist.Entry(id: "e1", song: self.song("old"), addedAt: self.day)]
        )]
        let video = YouTubeVideo(videoId: "v1", title: "Video v1", channelName: "Channel")
        library.likedVideos = [GuestVideoEntry(video: GuestVideo(video), addedAt: self.day)]
        return library
    }

    @Test("A playlist whose create timed out isn't sent again, and sending stops")
    func timedOutCreateStops() async {
        let music = MockYTMusicClient()
        music.shouldThrowError = YTMusicError.networkError(underlying: URLError(.timedOut))
        let youtube = MockYouTubeClient()
        let library = self.roadTripLibrary()
        var recorded: [String] = []
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { true },
            pause: .zero,
            playlistCreated: { recorded.append($0) }
        )

        let result = await uploader.send(GuestLibraryUploadPlan(library: library))

        #expect(result == GuestLibraryUploader.Result(sent: 0, failed: 0, outcome: .playlistMayExist(title: "Road Trip")))
        #expect(music.createPlaylistCalls.count == 1)
        #expect(recorded == [GuestPlaylistID.prefix + "road"])
        #expect(youtube.ratedVideos.isEmpty)
    }

    @Test("After a create went out, only a clear refusal shows nothing was made")
    func refusals() {
        #expect(GuestLibraryUploader.wasRefused(YTMusicError.apiError(message: "HTTP 400", code: 400)))
        #expect(GuestLibraryUploader.wasRefused(YTMusicError.authExpired))
        #expect(GuestLibraryUploader.wasRefused(YTMusicError.networkError(underlying: URLError(.notConnectedToInternet))))
        #expect(!GuestLibraryUploader.wasRefused(YTMusicError.apiError(message: "HTTP 503", code: 503)))
        #expect(!GuestLibraryUploader.wasRefused(YTMusicError.networkError(underlying: URLError(.timedOut))))
        #expect(!GuestLibraryUploader.wasRefused(YTMusicError.networkError(underlying: URLError(.networkConnectionLost))))
        #expect(!GuestLibraryUploader.wasRefused(YTMusicError.parseError(message: "Missing playlist ID")))
        // A success answer whose JSON can't be read.
        #expect(!GuestLibraryUploader.wasRefused(NSError(domain: NSCocoaErrorDomain, code: 3840)))
        #expect(RetryPolicy.once.maxAttempts == 1)
    }

    @Test("A create that fails before it goes out can be sent again and isn't reported as maybe on YouTube")
    func failureBeforeSending() async {
        let music = MockYTMusicClient()
        // As when the sign-in cookies are missing.
        music.createPlaylistErrorBeforeSend = YTMusicError.networkError(underlying: URLError(.timedOut))
        let youtube = MockYouTubeClient()
        var recorded: [String] = []
        var sending: [String] = []
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { true },
            pause: .zero,
            playlistCreated: { recorded.append($0) },
            playlistSending: { sending.append($0) }
        )

        let result = await uploader.send(GuestLibraryUploadPlan(library: self.roadTripLibrary()))

        #expect(result == GuestLibraryUploader.Result(sent: 1, failed: 1, outcome: .finished))
        #expect(recorded.isEmpty)
        #expect(sending.isEmpty)
        #expect(youtube.ratedVideos.map(\.videoId) == ["v1"])
    }

    @Test("A create whose success answer can't be read may exist, so it's recorded and sending stops")
    func unreadableSuccessAnswer() async {
        let music = MockYTMusicClient()
        music.shouldThrowError = NSError(domain: NSCocoaErrorDomain, code: 3840)
        let youtube = MockYouTubeClient()
        var recorded: [String] = []
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { true },
            pause: .zero,
            playlistCreated: { recorded.append($0) }
        )

        let result = await uploader.send(GuestLibraryUploadPlan(library: self.roadTripLibrary()))

        #expect(result == GuestLibraryUploader.Result(sent: 0, failed: 0, outcome: .playlistMayExist(title: "Road Trip")))
        #expect(recorded == [GuestPlaylistID.prefix + "road"])
        #expect(youtube.ratedVideos.isEmpty)
    }

    @Test("A create YouTube refuses loses its pending mark and can be sent again")
    func refusedCreate() async throws {
        let (ledger, cleanup) = try self.makeLedger()
        defer { cleanup() }
        let music = MockYTMusicClient()
        music.shouldThrowError = YTMusicError.apiError(message: "HTTP 400", code: 400)
        let youtube = MockYouTubeClient()
        let uploader = self.uploader(music: music, youtube: youtube, ledger: ledger)

        let result = await uploader.send(GuestLibraryUploadPlan(library: self.roadTripLibrary()))

        #expect(result == GuestLibraryUploader.Result(sent: 1, failed: 1, outcome: .finished))
        #expect(ledger.playlistIDs(onAccount: "scope-a").isEmpty)
    }

    @Test("The pending mark is written before the create goes out, and a leftover one keeps the next plan from resending")
    func pendingMarkBeforeSending() async throws {
        let (ledger, cleanup) = try self.makeLedger()
        defer { cleanup() }
        let road = GuestPlaylistID.prefix + "road"
        let music = MockYTMusicClient()
        let markedBeforeTheAnswer = Flag()
        music.beforeCreatePlaylistReturn = {
            markedBeforeTheAnswer.value = ledger.playlistIDs(onAccount: "scope-a").contains(road)
        }
        let uploader = self.uploader(music: music, youtube: MockYouTubeClient(), ledger: ledger)

        let result = await uploader.send(GuestLibraryUploadPlan(library: self.roadTripLibrary()))

        #expect(result.outcome == .finished)
        #expect(markedBeforeTheAnswer.value)
        #expect(ledger.playlistIDs(onAccount: "scope-a") == [road])

        // Quitting before the answer leaves only the mark.
        let (quit, cleanupQuit) = try self.makeLedger()
        defer { cleanupQuit() }
        quit.markPending(road, onAccount: "scope-a")
        let plan = GuestLibraryUploadPlan(library: self.roadTripLibrary(), skippingPlaylists: quit.playlistIDs(onAccount: "scope-a"))
        let creates = plan.items.filter { item in
            if case .createPlaylist = item {
                return true
            }
            return false
        }
        #expect(creates.isEmpty)
    }

    @Test("Pending marks count as on the account until cleared or recorded")
    func ledgerPendingMarks() throws {
        let (ledger, cleanup) = try self.makeLedger()
        defer { cleanup() }

        ledger.markPending("p1", onAccount: "scope-a")
        #expect(ledger.playlistIDs(onAccount: "scope-a") == ["p1"])
        #expect(ledger.playlistIDs(onAccount: "scope-b").isEmpty)
        ledger.clearPending("p1", onAccount: "scope-a")
        #expect(ledger.playlistIDs(onAccount: "scope-a").isEmpty)
        ledger.markPending("p2", onAccount: "scope-a")
        ledger.record(["p2"], onAccount: "scope-a")
        ledger.clearPending("p2", onAccount: "scope-a")
        // Recorded, so clearing a mark that's gone doesn't drop it.
        #expect(ledger.playlistIDs(onAccount: "scope-a") == ["p2"])
    }

    @Test("A session that expires mid-send asks for a new sign-in, not Stopped")
    func sessionExpiryAsksForSignIn() async {
        let music = MockYTMusicClient()
        music.beforeRateSongReturn = { @MainActor _, _ in
            // Expiring the session begins an account boundary before the
            // client throws, as AuthService.sessionExpired() does.
            LibraryMutationActions.beginAccountBoundary()
            LibraryMutationActions.endAccountBoundary()
        }
        music.rateSongErrors = [YTMusicError.authExpired]
        var library = GuestLibrarySnapshot()
        library.likedSongs = ["a", "b"].map { GuestLikedSong(song: self.song($0), likedAt: self.day) }
        let generation = LibraryMutationActions.currentAccountBoundaryGeneration
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: MockYouTubeClient(),
            isCurrent: { LibraryMutationActions.isAccountBoundaryCurrent(generation) },
            pause: .zero
        )

        let result = await uploader.send(GuestLibraryUploadPlan(library: library))
        await LibraryMutationActions.awaitAccountBoundaryDrain()

        #expect(result == GuestLibraryUploader.Result(sent: 0, failed: 0, outcome: .signInRequired))
        #expect(music.rateSongVideoIds.count == 1)
    }

    @Test("A playlist YouTube creates as the account changes is still recorded")
    func createdAsTheAccountChangesIsRecorded() async {
        let music = MockYTMusicClient()
        music.beforeCreatePlaylistReturn = {
            // An account switch begins while YouTube creates the playlist.
            LibraryMutationActions.beginAccountBoundary()
            LibraryMutationActions.endAccountBoundary()
        }
        let youtube = MockYouTubeClient()
        let library = self.roadTripLibrary()
        var recorded: [String] = []
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { true },
            pause: .zero,
            playlistCreated: { recorded.append($0) }
        )

        let result = await uploader.send(GuestLibraryUploadPlan(library: library))
        await LibraryMutationActions.awaitAccountBoundaryDrain()

        #expect(result.outcome == .stopped)
        #expect(recorded == [GuestPlaylistID.prefix + "road"])
        #expect(youtube.ratedVideos.isEmpty)
    }

    @Test("Stop doesn't cut a playlist create short, and the playlist it made is recorded")
    func stopWaitsForACreate() async {
        let music = MockYTMusicClient()
        let started = AsyncGate()
        let release = AsyncGate()
        let notCancelled = Flag()
        music.beforeCreatePlaylistReturn = {
            await started.open()
            await release.wait()
            // URLSession cancels a request whose task is cancelled.
            notCancelled.value = !Task.isCancelled
        }
        let youtube = MockYouTubeClient()
        let library = self.roadTripLibrary()
        var recorded: [String] = []
        let uploader = GuestLibraryUploader(
            musicClient: music,
            videoClient: youtube,
            isCurrent: { true },
            pause: .zero,
            playlistCreated: { recorded.append($0) }
        )

        let sending = Task { await uploader.send(GuestLibraryUploadPlan(library: library)) }
        await started.wait()
        sending.cancel()
        await release.open()
        let result = await sending.value
        await LibraryMutationActions.awaitAccountBoundaryDrain()

        #expect(notCancelled.value)
        #expect(result.outcome == .stopped)
        #expect(recorded == [GuestPlaylistID.prefix + "road"])
        #expect(youtube.ratedVideos.isEmpty)
    }

    @Test("A session that expires mid-copy asks for a sign-in, not Stopped")
    func copySessionExpiryAsksForSignIn() async {
        let music = MockYTMusicClient()
        music.beforeGetLikedSongsReturn = {
            // Expiring the session begins an account boundary before the
            // client throws, as AuthService.sessionExpired() does.
            LibraryMutationActions.beginAccountBoundary()
            LibraryMutationActions.endAccountBoundary()
        }
        music.shouldThrowError = YTMusicError.authExpired
        let generation = LibraryMutationActions.currentAccountBoundaryGeneration
        let copier = GoogleLibraryCopier(
            musicClient: music,
            videoClient: MockYouTubeClient(),
            isCurrent: { LibraryMutationActions.isAccountBoundaryCurrent(generation) },
            now: { self.day }
        )

        var expired = false
        do {
            _ = try await copier.copy()
        } catch YTMusicError.authExpired {
            expired = true
        } catch {}
        await LibraryMutationActions.awaitAccountBoundaryDrain()

        #expect(expired)
    }
}
