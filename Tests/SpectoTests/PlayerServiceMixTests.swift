import Foundation
import Testing
@testable import Specto

/// Tests for PlayerService+Queue mix functionality.
@Suite(.serialized, .tags(.service))
@MainActor
struct PlayerServiceMixTests {
    var playerService: PlayerService
    var mockClient: MockYTMusicClient

    init() {
        self.mockClient = MockYTMusicClient()
        self.playerService = PlayerService()
        self.playerService.setYTMusicClient(self.mockClient)
        // Enable hasUserInteractedThisSession to avoid mini player popup
        self.playerService.confirmPlaybackStarted()
    }

    // MARK: - playWithMix Tests

    @Test("playWithMix does nothing without client")
    func playWithMixNoClient() async {
        let service = PlayerService()
        // No client set

        await service.playWithMix(playlistId: "RDEM123", startVideoId: nil)

        #expect(service.queue.isEmpty)
    }

    @Test("playWithMix handles empty mix queue")
    func playWithMixEmptyQueue() async {
        // MockYTMusicClient returns empty by default

        await self.playerService.playWithMix(playlistId: "RDEM123", startVideoId: nil)

        #expect(self.playerService.queue.isEmpty)
    }

    // MARK: - fetchMoreMixSongsIfNeeded Tests

    @Test("fetchMoreMixSongsIfNeeded does nothing without continuation token")
    func fetchMoreMixSongsNoToken() async {
        self.playerService.mixContinuationToken = nil
        let songs = TestFixtures.makeSongs(count: 5)
        await self.playerService.playQueue(songs, startingAt: 4)

        await self.playerService.fetchMoreMixSongsIfNeeded()

        #expect(self.playerService.queue.count == 5)
    }

    @Test("fetchMoreMixSongsIfNeeded blocks account mix continuation while signed out")
    func fetchMoreMixSongsBlocksAccountContinuationWhileSignedOut() async {
        let authService = AuthService(webKitManager: MockWebKitManager())
        authService.completeLogin(sapisid: "placeholder")
        self.playerService.setAuthService(authService)
        self.playerService.mixContinuationToken = "account-mix-continuation"
        self.playerService.mixContinuationRequiresAuth = true
        let songs = TestFixtures.makeSongs(count: 5)
        await self.playerService.playQueue(songs, startingAt: 4)
        self.playerService.mixContinuationToken = "account-mix-continuation"
        self.playerService.mixContinuationRequiresAuth = true
        authService.sessionExpired()

        await self.playerService.fetchMoreMixSongsIfNeeded()

        #expect(self.mockClient.getMixQueueContinuationCallCount == 0)
        #expect(self.playerService.queue.count == 5)
    }

    @Test("pending radio queue is discarded after guest privacy boundary")
    func pendingRadioQueueDiscardedAfterGuestPrivacyBoundary() async {
        let seed = TestFixtures.makeSong(id: "radio-seed", title: "Radio Seed")
        self.mockClient.getRadioQueueDelay = .milliseconds(150)
        self.mockClient.radioQueueSongs[seed.videoId] = [
            seed,
            TestFixtures.makeSong(id: "radio-personalized", title: "Personalized Radio"),
        ]
        await self.playerService.play(song: seed)

        async let radio = self.playerService.fetchAndApplyRadioQueue(for: seed.videoId)
        try? await Task.sleep(for: .milliseconds(30))
        self.playerService.clearPlaybackForGuestStartup()
        _ = await radio

        #expect(self.playerService.queue.isEmpty)
        #expect(self.playerService.currentTrack == nil)
    }

    @Test("pending mix playback is discarded after guest privacy boundary")
    func pendingMixPlaybackDiscardedAfterGuestPrivacyBoundary() async {
        self.mockClient.mixQueueDelay = .milliseconds(150)
        self.mockClient.mixQueueResult = RadioQueueResult(
            songs: TestFixtures.makeSongs(count: 3),
            continuationToken: "guest-mix-continuation"
        )

        async let play: Void = self.playerService.playWithMix(playlistId: "RDEM123", startVideoId: nil)
        try? await Task.sleep(for: .milliseconds(30))
        self.playerService.clearPlaybackForGuestStartup()
        await play

        #expect(self.playerService.queue.isEmpty)
        #expect(self.playerService.currentTrack == nil)
    }

    @Test("fetchMoreMixSongsIfNeeded does nothing when not near end")
    func fetchMoreMixSongsNotNearEnd() async {
        self.playerService.mixContinuationToken = "some-token"
        let songs = TestFixtures.makeSongs(count: 20)
        await self.playerService.playQueue(songs, startingAt: 0)

        await self.playerService.fetchMoreMixSongsIfNeeded()

        // No change expected since we're at the beginning
        #expect(self.playerService.queue.count == 20)
    }

    // MARK: - Queue Management Tests

    @Test("clearQueue clears mixContinuationToken")
    func clearQueueClearsContinuationToken() async {
        self.playerService.mixContinuationToken = "some-token"
        let songs = TestFixtures.makeSongs(count: 3)
        await self.playerService.playQueue(songs, startingAt: 1)

        self.playerService.clearQueue()

        #expect(self.playerService.mixContinuationToken == nil)
    }

    @Test("playQueue clears mixContinuationToken")
    func playQueueClearsContinuationToken() async {
        self.playerService.mixContinuationToken = "some-token"
        let songs = TestFixtures.makeSongs(count: 3)

        await self.playerService.playQueue(songs, startingAt: 0)

        #expect(self.playerService.mixContinuationToken == nil)
    }

    // MARK: - playWithRadio Tests

    @Test("playWithRadio clears mixContinuationToken")
    func playWithRadioClearsContinuationToken() async {
        self.playerService.mixContinuationToken = "some-token"
        let song = TestFixtures.makeSong(id: "radio-seed")

        await self.playerService.playWithRadio(song: song)

        #expect(self.playerService.mixContinuationToken == nil)
    }

    @Test("playWithRadio sets initial queue with seed song")
    func playWithRadioSetsInitialQueue() async {
        let song = TestFixtures.makeSong(id: "radio-seed", title: "Seed Song")

        await self.playerService.playWithRadio(song: song)

        #expect(self.playerService.queue.count >= 1)
        #expect(self.playerService.queue.first?.videoId == "radio-seed")
        #expect(self.playerService.currentIndex == 0)
    }

    // MARK: - insertNextInQueue Tests

    @Test("insertNextInQueue inserts songs after current track")
    func insertNextInQueue() async {
        let queue = TestFixtures.makeSongs(count: 3)
        await self.playerService.playQueue(queue, startingAt: 0)

        let newSongs = [
            TestFixtures.makeSong(id: "new-1", title: "New Song 1"),
            TestFixtures.makeSong(id: "new-2", title: "New Song 2"),
        ]

        self.playerService.insertNextInQueue(newSongs)

        #expect(self.playerService.queue.count == 5)
        #expect(self.playerService.queue[1].videoId == "new-1")
        #expect(self.playerService.queue[2].videoId == "new-2")
    }

    @Test("insertNextInQueue with empty array does nothing")
    func insertNextInQueueEmpty() async {
        let queue = TestFixtures.makeSongs(count: 3)
        await self.playerService.playQueue(queue, startingAt: 0)

        self.playerService.insertNextInQueue([])

        #expect(self.playerService.queue.count == 3)
    }

    // MARK: - appendToQueue Tests

    @Test("appendToQueue adds songs to end")
    func appendToQueue() async {
        let queue = TestFixtures.makeSongs(count: 2)
        await self.playerService.playQueue(queue, startingAt: 0)

        let newSongs = [
            TestFixtures.makeSong(id: "appended-1"),
            TestFixtures.makeSong(id: "appended-2"),
        ]

        self.playerService.appendToQueue(newSongs)

        #expect(self.playerService.queue.count == 4)
        #expect(self.playerService.queue.last?.videoId == "appended-2")
    }

    @Test("appendToQueue with empty array does nothing")
    func appendToQueueEmpty() async {
        let queue = TestFixtures.makeSongs(count: 2)
        await self.playerService.playQueue(queue, startingAt: 0)

        self.playerService.appendToQueue([])

        #expect(self.playerService.queue.count == 2)
    }

    // MARK: - removeFromQueue Tests

    @Test("Removing songs above the current one keeps it current")
    func removeFromQueueAdjustsIndex() async {
        let queue = TestFixtures.makeSongs(count: 5)
        await self.playerService.playQueue(queue, startingAt: 2)

        self.playerService.removeFromQueue(entryIDs: Set(self.playerService.queueEntryIDs[0 ... 1]))

        #expect(self.playerService.queue.map(\.videoId) == ["video-2", "video-3", "video-4"])
        #expect(self.playerService.currentTrack?.videoId == "video-2")
        #expect(self.playerService.currentIndex == 0)
    }

    // MARK: - reorderQueue Tests

    @Test("Moving a song below the current one keeps it current")
    func reorderQueueKeepsCurrentTrack() async {
        let queue = TestFixtures.makeSongs(count: 4)
        await self.playerService.playQueue(queue, startingAt: 1)

        let entryIDs = self.playerService.queueEntryIDs
        self.playerService.reorderQueue(entryID: entryIDs[0], before: entryIDs[3])

        #expect(self.playerService.queue[0].videoId == "video-1")
        #expect(self.playerService.queue[1].videoId == "video-2")
        #expect(self.playerService.queue[2].videoId == "video-0")
        #expect(self.playerService.queue[3].videoId == "video-3")
        #expect(self.playerService.currentIndex == 0)
    }

    @Test("The current song can't be moved")
    func reorderQueueRefusesCurrentTrack() async {
        let queue = TestFixtures.makeSongs(count: 3)
        await self.playerService.playQueue(queue, startingAt: 0)

        self.playerService.reorderQueue(entryID: self.playerService.queueEntryIDs[0], before: nil)

        #expect(self.playerService.queue[0].videoId == "video-0")
        #expect(self.playerService.queue[1].videoId == "video-1")
        #expect(self.playerService.queue[2].videoId == "video-2")
        #expect(self.playerService.currentIndex == 0)
    }

    // MARK: - shuffleQueue Tests

    @Test("shuffleQueue keeps current track at front")
    func shuffleQueueKeepsCurrentAtFront() async {
        let queue = TestFixtures.makeSongs(count: 10)
        await self.playerService.playQueue(queue, startingAt: 5)

        self.playerService.shuffleQueue()

        #expect(self.playerService.queue.count == 10)
        #expect(self.playerService.queue[0].videoId == "video-5")
        #expect(self.playerService.currentIndex == 0)
    }

    @Test("shuffleQueue does nothing with single song")
    func shuffleQueueSingleSong() async {
        let queue = [TestFixtures.makeSong(id: "only-one")]
        await self.playerService.playQueue(queue, startingAt: 0)

        self.playerService.shuffleQueue()

        #expect(self.playerService.queue.count == 1)
        #expect(self.playerService.queue[0].videoId == "only-one")
    }
}
