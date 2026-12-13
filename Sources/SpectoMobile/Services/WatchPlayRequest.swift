import Observation
import UIKit

// MARK: - WatchPlayRequest

/// The Watch's "Play on iPhone", carried out here, and what came of it for the Watch to say.
@MainActor
enum WatchPlayRequest {
    /// How long the video has to start before the Watch hears it didn't. iOS gives an app it woke
    /// for the Watch only a short while to run.
    static let startWait: Duration = .seconds(10)

    private static let logger = DiagnosticsLogger.player

    /// Opens the video's page, and plays the video.
    ///
    /// On screen, the page starts it, as a tap on the video would. Off screen no page appears to
    /// do that, so the video is started here, in the own player where YouTube has a stream for
    /// it: iOS doesn't let the web player start a sound off screen. It lets the own player do so
    /// only sometimes (when Specto was the last to play, as a rule); otherwise taking the sound
    /// fails, `PlaybackSession` logs why, and the video waits on its page until Specto is opened,
    /// where it starts.
    static func play(videoId: String, router: AppRouter, player: YouTubePlayerService, auth: AuthService) async -> SpectoLink.PlayOutcome {
        let video = YouTubeVideo(videoId: videoId, title: YouTubePlayerService.linkPlaceholderTitle)
        let isOnScreen = UIApplication.shared.applicationState == .active
        let time = BackgroundTime(name: "Specto.playForWatch")
        defer { time.end() }

        router.open(video: video)
        if player.currentVideo?.videoId == videoId {
            // Its page shows it where it is, paused or not: the Watch asked for it to play.
            if !player.isPlaying {
                player.resume()
            }
        } else if !isOnScreen {
            // The web player can't start a sound off screen; the own player gets the first try.
            MobilePlaybackController.shared.preferringOwnPlayer {
                player.play(video: video, usesCookieFreeDataStore: auth.shouldUseCookieFreePlaybackDataStore)
            }
        }

        let started = await self.waitUntilPlaying(videoId, player: player)
        let place = isOnScreen ? "on screen" : "off screen"
        if started {
            self.logger.info("Play on iPhone: playing, asked \(place, privacy: .public)")
            return .playing
        }
        // Specto may have been opened during the wait: then its page is in view, and says why.
        let isOnScreenNow = UIApplication.shared.applicationState == .active
        self.logger.error(
            "Play on iPhone: not playing \(Int(self.startWait.components.seconds)) s later, asked \(place, privacy: .public), on screen now: \(isOnScreenNow)"
        )
        return isOnScreenNow ? .failed : .waiting
    }

    /// Lets the Watch's requests play here. Called once, as the app starts: before any window,
    /// which an app iOS launched in the background for the Watch doesn't have.
    static func connect(services: AppServices, router: AppRouter) {
        self.forgetWaitingVideoOncePlaying(services.player)
        services.watchLink.onPlayRequest = { [router, services] videoId in
            await self.play(videoId: videoId, router: router, player: services.player, auth: services.auth)
        }
    }

    /// Forgets a video the Watch left waiting once anything plays: the viewer has moved on, and
    /// the video must not start by itself when Specto is next opened.
    private static func forgetWaitingVideoOncePlaying(_ player: YouTubePlayerService) {
        withObservationTracking {
            _ = player.isPlaying
        } onChange: {
            Task { @MainActor in
                if player.isPlaying {
                    WaitingVideo.clear()
                }
                self.forgetWaitingVideoOncePlaying(player)
            }
        }
    }

    private static func waitUntilPlaying(_ videoId: String, player: YouTubePlayerService) async -> Bool {
        let deadline = ContinuousClock.now + self.startWait
        while ContinuousClock.now < deadline {
            if player.isPlaying, player.currentVideo?.videoId == videoId {
                return true
            }
            try? await Task.sleep(for: .milliseconds(250))
        }
        return false
    }
}
