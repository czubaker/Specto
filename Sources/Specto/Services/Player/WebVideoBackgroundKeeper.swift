import Foundation

// MARK: - WebVideoBackgroundKeeper

/// Starts a web video again after WebKit paused it because its app left the screen.
///
/// WebKit pauses a page's video the moment the app goes to the background, and lets it be started
/// again there. So it is started again: after `delay`, because a video started at once plays in
/// name only (its position stood still for as long as the app was away, three times out of three
/// on an iPhone, 2026-12-04), and then looked at again, as a start may not take.
///
/// What the video is doing is asked of its page every time (`YouTubePageVideoState`). The player
/// service's own idea of it can be a second behind just then, and going by that once left a
/// video silent until the app was opened again.
@MainActor
struct WebVideoBackgroundKeeper {
    /// From the app's leaving the screen to the first look at the video.
    ///
    /// The sound is missing for this long and for the quarter of a second the app takes to get
    /// to it while it leaves: 0.23 to 0.24 s on an iPhone, against 0.6 to 0.75 s with the 450 ms
    /// this began with. With waits of 0, 120, 250 and 450 ms by turns, all nine starts of two
    /// days' use took (2026-12-06). Even no wait put the start a quarter of a second after the
    /// pause, so the start that plays in name only is the one made inside the page's own
    /// `pause` handler, not one made this soon after it.
    var delay: Duration = .milliseconds(120)

    /// Between one look and the next.
    var interval: Duration = .seconds(1)

    /// How many times the video is looked at.
    var looks = 4

    /// - Parameters:
    ///   - isWanted: whether the app is still away with the same video in the web player.
    ///   - videoState: asks the page what its video is doing.
    ///   - resume: starts the video again.
    func keepGoing(
        isWanted: @MainActor () -> Bool,
        videoState: @MainActor () async -> YouTubePageVideoState,
        resume: @MainActor () -> Void
    ) async {
        try? await Task.sleep(for: self.delay)
        for look in 0 ..< self.looks {
            if look > 0 {
                try? await Task.sleep(for: self.interval)
            }
            guard !Task.isCancelled, isWanted() else { return }
            let state = await videoState()
            // The answer took a moment, and the app may be back on screen by now.
            guard !Task.isCancelled, isWanted() else { return }
            switch state {
            case .pausedFromOutside:
                resume()
            case .playing, .stopped:
                return
            }
        }
    }
}

// MARK: - WebVideoLeavingNote

/// Which video the viewer left playing in the web player, for the moment the app reaches the
/// background.
///
/// It is noted while the app is still active. Once the app is in the background, the player
/// service's idea of what plays can't be gone by: WebKit's pause, made in that moment, reaches the
/// service late and looks like the viewer's own.
///
/// Between the two the app can stay on screen without being active, under Control Center or the
/// notifications, and the viewer can pause there and then lock the phone. That pause is theirs,
/// and the service has heard of it by the time the app is in the background.
struct WebVideoLeavingNote {
    /// How long after the app went to the background the player service may still be behind:
    /// the latest report seen came 1.3 seconds after its pause, and the keeper is done in under
    /// four.
    static let serviceCatchesUpWithin: Duration = .seconds(5)

    private var videoId: String?
    private var wentToBackgroundAt: ContinuousClock.Instant?

    /// Back from a stay in the background too short for the service to have caught up, and
    /// not active since: the app is only passed through.
    private var isPassingThrough = false

    /// The app stops being active. `playingVideoId` is what the web player plays, when it plays.
    mutating func willResignActive(playingVideoId: String?) {
        self.videoId = playingVideoId
        self.isPassingThrough = false
    }

    mutating func willEnterForeground(at now: ContinuousClock.Instant = .now) {
        self.isPassingThrough = self.wentToBackgroundAt.map { now - $0 < Self.serviceCatchesUpWithin } ?? false
    }

    /// The app is in the background: the video to keep going there, when there is one.
    ///
    /// - Parameter isPlaying: what the player service says in this moment. When it says the
    ///   video does not play, it has heard of a pause, and WebKit's own is too new to be that
    ///   one. Except in passing through: then it may still be WebKit's pause from the stay in
    ///   the background just before, and the note stands. After a longer stay it is a pause
    ///   the viewer made there, from the lock screen.
    mutating func didEnterBackground(isPlaying: Bool, at now: ContinuousClock.Instant = .now) -> String? {
        if !isPlaying, !self.isPassingThrough {
            self.videoId = nil
        }
        self.wentToBackgroundAt = now
        return self.videoId
    }
}
