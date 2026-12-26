import Foundation
@testable import Specto

@MainActor
final class MockPlayerService: PlayerServiceProtocol {
    var state: PlayerService.PlaybackState = .idle
    var currentTrack: Song?
    var shuffleEnabled = false
    var queue: [Song] = []
    var currentIndex = 0
    var activePlaybackQueueIndex: Int? {
        guard let currentTrack,
              queue[safe: currentIndex]?.videoId == currentTrack.videoId
        else { return nil }
        return self.currentIndex
    }

    var isPlaying: Bool {
        self.state.isPlaying
    }

    private(set) var nextCallCount = 0
    private(set) var clearQueueCallCount = 0
    private(set) var appendToQueueCallCount = 0
    private(set) var playQueueCallCount = 0
    private var musicPlaybackIntentGeneration: UInt64 = 0
    private var musicPlaybackReservationGeneration: UInt64 = 0
    private var queueMutationGeneration = 0

    func pause() async {
        self.advancePlaybackOwnership()
        self.state = .paused
    }

    func resume() async {
        self.advancePlaybackOwnership()
        self.state = .playing
    }

    func next() async {
        self.advancePlaybackOwnership()
        self.nextCallCount += 1
    }

    func previous() async {
        self.advancePlaybackOwnership()
    }

    func toggleShuffle() {
        self.advancePlaybackOwnership()
        self.shuffleEnabled.toggle()
    }

    private func advancePlaybackOwnership() {
        self.musicPlaybackIntentGeneration &+= 1
        self.musicPlaybackReservationGeneration &+= 1
    }

    func reserveMusicPlaybackIntent() -> MusicPlaybackReservation {
        self.musicPlaybackReservationGeneration &+= 1
        return MusicPlaybackReservation(
            playbackGeneration: self.musicPlaybackIntentGeneration,
            reservationGeneration: self.musicPlaybackReservationGeneration,
            queueMutationGeneration: self.queueMutationGeneration,
            queueEntryID: nil,
            videoID: self.currentTrack?.videoId
        )
    }

    func acceptsMusicPlaybackReservation(_ reservation: MusicPlaybackReservation) -> Bool {
        reservation.playbackGeneration == self.musicPlaybackIntentGeneration
            && reservation.reservationGeneration == self.musicPlaybackReservationGeneration
            && reservation.videoID == self.currentTrack?.videoId
    }

    func claimMusicPlaybackIntent(_ reservation: MusicPlaybackReservation) -> MusicPlaybackIntent? {
        guard reservation.playbackGeneration == self.musicPlaybackIntentGeneration,
              reservation.reservationGeneration == self.musicPlaybackReservationGeneration
        else { return nil }
        self.musicPlaybackIntentGeneration &+= 1
        self.musicPlaybackReservationGeneration &+= 1
        return MusicPlaybackIntent(generation: self.musicPlaybackIntentGeneration)
    }

    func acceptsMusicPlaybackIntent(_ intent: MusicPlaybackIntent) -> Bool {
        intent.generation == self.musicPlaybackIntentGeneration
    }

    func reserveQueueMutation() -> Int {
        self.queueMutationGeneration
    }

    func acceptsQueueMutation(_ generation: Int) -> Bool {
        generation == self.queueMutationGeneration
    }

    func playQueue(
        _ songs: [Song],
        startingAt index: Int,
        deferringSmartShuffleFill: Bool,
        intent: MusicPlaybackIntent
    ) async -> Int? {
        guard self.acceptsMusicPlaybackIntent(intent), !songs.isEmpty else { return nil }
        self.queueMutationGeneration += 1
        self.playQueueCallCount += 1
        self.queue = songs
        self.currentIndex = min(max(index, 0), max(0, songs.count - 1))
        self.currentTrack = songs[safe: self.currentIndex]
        self.state = songs.isEmpty ? .idle : .playing
        return deferringSmartShuffleFill ? self.queueMutationGeneration : nil
    }

    func clearQueue() {
        self.advancePlaybackOwnership()
        self.queueMutationGeneration += 1
        self.clearQueueCallCount += 1
        if let currentTrack = self.currentTrack {
            self.queue = [currentTrack]
            self.currentIndex = 0
        } else {
            self.queue = []
            self.currentIndex = 0
        }
    }

    func shuffleQueue() {
        self.advancePlaybackOwnership()
        self.queue = Array(self.queue.reversed())
    }

    func appendToQueue(_ songs: [Song]) {
        self.appendToQueueCallCount += 1
        self.queue.append(contentsOf: songs)
    }

    func likeCurrentTrack() {}

    func dislikeCurrentTrack() {}
}
