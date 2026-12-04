import Foundation
import Observation

// MARK: - GuestHistoryRecorder

/// Writes the Guest's listening history (ADR-0069).
///
/// A Google account's history is kept by YouTube Music when the player loads a
/// track. The Guest has no account, so this records a play once a track is
/// actually playing in the player, once per track change.
@MainActor
final class GuestHistoryRecorder {
    private let playerService: PlayerService
    private let authService: AuthService
    private let library: GuestLibrary
    private var lastRecordedVideoId: String?
    private var isObserving = false

    init(playerService: PlayerService, authService: AuthService, library: GuestLibrary = .shared) {
        self.playerService = playerService
        self.authService = authService
        self.library = library
    }

    func start() {
        guard !self.isObserving else { return }
        self.isObserving = true
        self.observe()
    }

    private struct Observed {
        let track: Song?
        let isPlaying: Bool
        let playingVideoId: String?
        let usesGuestLibrary: Bool
    }

    private func observe() {
        let observed = withObservationTracking {
            Observed(
                track: self.playerService.currentTrack,
                isPlaying: self.playerService.isPlaying,
                playingVideoId: self.playerService.playbackStateVideoId,
                usesGuestLibrary: self.authService.usesGuestLibrary
            )
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.observe()
            }
        }
        self.apply(observed)
    }

    /// Records a play when one began. Runs outside observation tracking, so
    /// writing the history doesn't re-arm it.
    private func apply(_ observed: Observed) {
        guard let track = observed.track else {
            self.lastRecordedVideoId = nil
            return
        }
        if self.lastRecordedVideoId != nil, self.lastRecordedVideoId != track.videoId {
            self.lastRecordedVideoId = nil
        }
        guard observed.usesGuestLibrary, observed.isPlaying,
              observed.playingVideoId == nil || observed.playingVideoId == track.videoId,
              self.lastRecordedVideoId != track.videoId
        else { return }
        self.lastRecordedVideoId = track.videoId
        self.library.recordPlay(track)
    }
}
