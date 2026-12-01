import Foundation

// MARK: - Music Video in the Full Screen Player

extension PlayerService {
    static let prefersVideoInNowPlayingKey = "nowPlaying.prefersVideo"

    /// Whether the current track has a music video to show: the page's
    /// Song/Video switch, or the track's own metadata.
    var canShowCurrentTrackVideo: Bool {
        guard let track = self.currentTrack else { return false }
        if UITestConfig.isUITestMode,
           UITestConfig.environmentValue(for: UITestConfig.mockHasVideoKey) == "true"
        {
            return true
        }
        return self.currentTrackHasVideo
            || track.musicVideoType?.hasVideoContent == true
            || track.hasVideo == true
    }

    /// Whether the full screen player shows the music video now (ADR-0064).
    /// Not while the video window or the mini player holds the player, since
    /// the one player can only be in one place.
    var isNowPlayingVideoVisible: Bool {
        guard self.showFullScreenPlayer,
              self.prefersVideoInNowPlaying,
              !self.showVideo,
              !self.shouldHostPlaybackInMiniPlayer,
              SettingsManager.shared.appSource == .music
        else { return false }
        return self.isNowPlayingVideoHeld || self.canShowCurrentTrackVideo
    }

    /// The full screen player started showing the video. It's held through
    /// the switch to video, which can report a track change and hide the
    /// page's Song/Video switch that detection reads.
    func nowPlayingVideoDidAppear() {
        self.isNowPlayingVideoHeld = true
        self.videoWindowDidOpen()
    }

    func nowPlayingVideoDidDisappear() {
        self.isNowPlayingVideoHeld = false
    }

    /// After a confirmed track change, the new track decides: its video if it
    /// has one, its artwork if not.
    func releaseNowPlayingVideoAfterTrackChange() {
        guard self.isNowPlayingVideoHeld, !self.isVideoGracePeriodActive else { return }
        self.isNowPlayingVideoHeld = false
        if self.isNowPlayingVideoVisible {
            self.nowPlayingVideoDidAppear()
        }
    }
}
