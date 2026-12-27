import Foundation

// MARK: - PlayerServiceProtocol

/// What the command bar needs of the player: `CommandExecutor` and `CommandBarViewModel` work
/// through it, so their tests can put a mock in its place.
@MainActor
protocol PlayerServiceProtocol: AnyObject, Sendable {
    /// Whether playback is active.
    var isPlaying: Bool { get }

    /// Whether shuffle mode is enabled.
    var shuffleEnabled: Bool { get }

    /// Playback queue.
    var queue: [Song] { get }

    /// Index of the queue entry that actually owns playback, or nil for detached playback.
    var activePlaybackQueueIndex: Int? { get }

    // MARK: - Playback Control

    /// Pauses playback.
    func pause() async

    /// Resumes playback.
    func resume() async

    /// Skips to next track.
    func next() async

    /// Goes to previous track.
    func previous() async

    /// Toggles shuffle mode.
    func toggleShuffle()

    /// Reserves native playback ownership without changing the current intent.
    func reserveMusicPlaybackIntent() -> MusicPlaybackReservation

    /// Claims a reservation only if no newer playback intent has superseded it.
    func claimMusicPlaybackIntent(_ reservation: MusicPlaybackReservation) -> MusicPlaybackIntent?

    /// Whether an unclaimed reservation still names the current playback context.
    func acceptsMusicPlaybackReservation(_ reservation: MusicPlaybackReservation) -> Bool

    /// Captures the queue context for queue-only deferred mutations.
    func reserveQueueMutation() -> Int

    /// Whether a queue-only mutation still targets the same queue context.
    func acceptsQueueMutation(_ generation: Int) -> Bool

    /// Whether the supplied native playback intent still owns mutations.
    func acceptsMusicPlaybackIntent(_ intent: MusicPlaybackIntent) -> Bool

    /// Conditionally plays a queue under a previously claimed native intent.
    @discardableResult
    func playQueue(
        _ songs: [Song],
        startingAt index: Int,
        deferringSmartShuffleFill: Bool,
        intent: MusicPlaybackIntent
    ) async -> Int?

    /// Clears the queue while preserving the current track when possible.
    func clearQueue()

    /// Shuffles the current queue order.
    func shuffleQueue()

    /// Appends songs to the end of the queue.
    func appendToQueue(_ songs: [Song])

    // MARK: - Like Actions

    /// Likes the current track.
    func likeCurrentTrack()

    /// Dislikes the current track.
    func dislikeCurrentTrack()
}
