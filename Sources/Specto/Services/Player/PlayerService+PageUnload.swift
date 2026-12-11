import Foundation

// MARK: - Freeing the Paused Page (ADR-0074)

@MainActor
extension PlayerService {
    /// Whether the freed page is still being kept away: the track waits as a
    /// deferred restore, so the persistent player must not mount and load a
    /// page for it. Resuming, or playing anything else, ends the deferred
    /// restore and lets the player mount again.
    var holdsPlaybackPageUnloaded: Bool {
        self.isPlaybackPageUnloaded && self.isPendingRestoredLoadDeferred
    }

    /// Whether the music page can be freed now: it holds a paused track,
    /// nothing is loading or restoring, and nothing shows the page, such as
    /// the video window or the full screen player's music video. A page
    /// that plays to AirPlay keeps its route, so it stays.
    func canUnloadPausedPlaybackPage(hasPage: Bool) -> Bool {
        hasPage
            && self.currentTrack != nil
            && self.state == .paused
            && !self.isAwaitingPlaybackConfirmation
            && !self.shouldResumeAfterInterruption
            && !self.isRestoringPlaybackSession
            && self.pendingNativeQueueAdvanceVideoId == nil
            && !self.isShowingAd
            && !self.showVideo
            && !self.isNowPlayingVideoVisible
            && !self.isAirPlayConnected
    }

    /// Turns the paused track into a deferred restore before its page goes,
    /// as a paused account switch does: pressing play loads it again at the
    /// same position (`pendingRestoredSeek`). A restore that is already
    /// deferred keeps its own target.
    func prepareForPlaybackPageUnload() {
        guard let currentTrack = self.currentTrack else { return }
        if !self.isPendingRestoredLoadDeferred {
            self.pendingRestoredSeek = self.progress > 0 ? self.progress : nil
            self.pendingPlayVideoId = currentTrack.videoId
            self.isPendingRestoredLoadDeferred = true
            self.shouldForcePendingRestoredLoad = true
            self.hasIssuedAutoplayPauseDuringDeferredRestore = false
            self.state = .paused
        }
        self.isPlaybackPageUnloaded = true
    }
}
