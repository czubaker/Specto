import Foundation
import Observation

// MARK: - GuestWatchRecorder

/// Writes the Guest's YouTube watch history, with where each video stopped
/// (ADR-0069).
///
/// A Google account's history is kept by YouTube. The Guest has no account,
/// so this records a watch once a video actually plays, and samples its
/// position while it plays. Positions stay in memory and are written on pause,
/// when the video changes, and when the app quits, rather than every few
/// seconds into a file that can hold thousands of entries.
@MainActor
final class GuestWatchRecorder {
    private let player: YouTubePlayerService
    private let authService: AuthService
    private let library: GuestLibrary
    private let sampleInterval: Duration
    private var recordedVideoId: String?
    private var sampler: Task<Void, Never>?
    private var isObserving = false

    init(
        player: YouTubePlayerService,
        authService: AuthService,
        library: GuestLibrary = .shared,
        sampleInterval: Duration = .seconds(5)
    ) {
        self.player = player
        self.authService = authService
        self.library = library
        self.sampleInterval = sampleInterval
    }

    func start() {
        guard !self.isObserving else { return }
        self.isObserving = true
        self.observe()
    }

    private struct Observed {
        let video: YouTubeVideo?
        let isPlaying: Bool
        let isShowingAd: Bool
        /// The next video is still loading: the player's progress isn't its yet.
        let isPlaybackLoading: Bool
        let usesGuestLibrary: Bool
    }

    private func observe() {
        let observed = withObservationTracking {
            Observed(
                video: self.player.currentVideo,
                isPlaying: self.player.isPlaying,
                isShowingAd: self.player.isShowingAd,
                isPlaybackLoading: self.player.isPlaybackLoading,
                usesGuestLibrary: self.authService.usesGuestLibrary
            )
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observe()
            }
        }
        self.apply(observed)
    }

    /// Runs outside observation tracking, so writing history doesn't re-arm it.
    private func apply(_ observed: Observed) {
        // Left the video, or the Guest: write where it stopped.
        if let recorded = self.recordedVideoId,
           recorded != observed.video?.videoId || !observed.usesGuestLibrary
        {
            self.library.saveWatchPositions()
            self.recordedVideoId = nil
        }
        guard observed.usesGuestLibrary, let video = observed.video else {
            self.stopSampling()
            return
        }
        // A like or Watch Later on the open video then stores how it looks
        // without asking YouTube. What a card or the watch page showed wins
        // over the player's copy, which may still be a link's stand-in or
        // carry the previous video's channel after the page moved on.
        if self.library.videoHint(videoId: video.videoId) == nil {
            self.library.rememberVideo(video)
        }
        let shown = self.library.videoHint(videoId: video.videoId) ?? GuestVideo(video)
        if self.recordedVideoId == video.videoId {
            // The title can arrive after the watch began.
            self.library.updateWatchMetadata(shown)
        }
        if observed.isPlaying, !observed.isShowingAd, !observed.isPlaybackLoading {
            if self.recordedVideoId != video.videoId {
                self.recordedVideoId = video.videoId
                self.library.recordWatch(shown)
            }
            if !video.isLive {
                self.startSampling()
            }
        } else {
            self.stopSampling()
            // Paused: keep the position it stopped at.
            if self.recordedVideoId == video.videoId, !observed.isShowingAd {
                self.sample()
                self.library.saveWatchPositions()
            }
        }
    }

    private func sample() {
        guard let videoId = self.recordedVideoId,
              self.player.currentVideo?.videoId == videoId,
              !self.player.isShowingAd,
              !self.player.isPlaybackLoading,
              self.player.currentVideo?.isLive != true
        else { return }
        self.library.updateWatchPosition(videoId: videoId, position: self.player.progress, duration: self.player.duration)
    }

    private func startSampling() {
        guard self.sampler == nil else { return }
        let interval = self.sampleInterval
        self.sampler = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                self.sample()
            }
        }
    }

    private func stopSampling() {
        self.sampler?.cancel()
        self.sampler = nil
    }
}
