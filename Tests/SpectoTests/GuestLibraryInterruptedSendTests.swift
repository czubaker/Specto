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

    @Test("Only a lost or unreadable response leaves a request's outcome unknown")
    func unknownOutcomes() {
        #expect(GuestLibraryUploader.mayHaveTakenEffect(YTMusicError.networkError(underlying: URLError(.timedOut))))
        #expect(GuestLibraryUploader.mayHaveTakenEffect(YTMusicError.networkError(underlying: URLError(.networkConnectionLost))))
        #expect(GuestLibraryUploader.mayHaveTakenEffect(YTMusicError.parseError(message: "Missing playlist ID")))
        #expect(!GuestLibraryUploader.mayHaveTakenEffect(YTMusicError.networkError(underlying: URLError(.notConnectedToInternet))))
        #expect(!GuestLibraryUploader.mayHaveTakenEffect(YTMusicError.apiError(message: "HTTP 400", code: 400)))
        #expect(RetryPolicy.once.maxAttempts == 1)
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
