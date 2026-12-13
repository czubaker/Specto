import AVFAudio
import SwiftUI
import UIKit

// MARK: - PlaybackSession

/// What iOS needs around the players for sound to behave like a media app's.
@MainActor
final class PlaybackSession {
    private let player: YouTubePlayerService
    private static let logger = DiagnosticsLogger.player

    /// The video YouTube's web player was playing when the app began to leave the screen.
    private var leaving = WebVideoLeavingNote()

    private var keepingSoundGoing: Task<Void, Never>?

    init(player: YouTubePlayerService) {
        self.player = player
        // Play with the silent switch on, and keep playing with the screen locked.
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        } catch {
            Self.logger.error("Could not set the audio session category: \(error.localizedDescription)")
        }
        self.observeLeavingTheScreen()
    }

    /// Takes the sound for Specto. Called when a player starts; Picture in Picture and the lock
    /// screen controls need an active session.
    ///
    /// Not on the main thread: taking the sound waits for the system's audio service, and the
    /// screen would stand still for as long. A player that starts meanwhile takes the sound
    /// itself.
    static func activateAudio() {
        Task.detached(priority: .userInitiated) {
            do {
                try AVAudioSession.sharedInstance().setActive(true)
            } catch {
                DiagnosticsLogger.player.error("Could not activate the audio session: \(error.localizedDescription)")
            }
        }
    }

    func scenePhaseChanged(to phase: ScenePhase) {
        guard self.player.currentVideo != nil else { return }
        let position = Int(self.player.progress)
        Self.logger.info("Scene is \(String(describing: phase)); playing: \(self.player.isPlaying), at \(position) s")
    }

    // MARK: Sound that carries on off screen

    /// WebKit pauses a page's video when its app leaves the screen. A video that was playing in
    /// YouTube's web player is started again a moment later, so the sound carries on in the
    /// background (`WebVideoBackgroundKeeper`). Specto's own player carries on by itself.
    ///
    /// The app's own notifications say when, not the scene's phase: WebKit goes by the same
    /// ones, and the phase comes up to a tenth of a second after them.
    private func observeLeavingTheScreen() {
        let center = NotificationCenter.default
        center.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.noteWhatPlays()
            }
        }
        center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.keepWebSoundGoing()
            }
        }
        center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // Back on screen, WebKit starts what it paused by itself.
                self?.keepingSoundGoing?.cancel()
                self?.leaving.willEnterForeground()
            }
        }
    }

    /// What plays is noted while the app is still on screen. Once it is leaving, the player
    /// service's idea of that is no longer to go by: the pause WebKit is about to make reaches
    /// it late, and looks like the viewer's own.
    private func noteWhatPlays() {
        let playsInWebPlayer = MobilePlaybackController.shared.engine == .web && self.player.isPlaying
        self.leaving.willResignActive(playingVideoId: playsInWebPlayer ? self.player.currentVideo?.videoId : nil)
    }

    private func keepWebSoundGoing() {
        self.keepingSoundGoing?.cancel()
        guard let videoId = self.leaving.didEnterBackground(isPlaying: self.player.isPlaying) else { return }
        let player = self.player
        // Until the video plays again the app makes no sound, and iOS may stop a silent app
        // that has left the screen at any moment.
        let time = BackgroundTime(name: "Specto.keepSoundGoing")
        self.keepingSoundGoing = Task {
            await WebVideoBackgroundKeeper().keepGoing(
                isWanted: {
                    MobilePlaybackController.shared.engine == .web && player.currentVideo?.videoId == videoId
                },
                videoState: { await YouTubeWatchWebView.shared.videoState() },
                resume: {
                    Self.logger.info("WebKit paused the video for leaving the screen; starting it again")
                    player.resume()
                }
            )
            time.end()
        }
    }
}

// MARK: - BackgroundTime

/// Time for the app to go on running after it left the screen, asked of iOS.
@MainActor
private final class BackgroundTime {
    private var task = UIBackgroundTaskIdentifier.invalid

    init(name: String) {
        self.task = UIApplication.shared.beginBackgroundTask(withName: name) { [weak self] in
            MainActor.assumeIsolated {
                self?.end()
            }
        }
    }

    func end() {
        guard self.task != .invalid else { return }
        UIApplication.shared.endBackgroundTask(self.task)
        self.task = .invalid
    }
}
