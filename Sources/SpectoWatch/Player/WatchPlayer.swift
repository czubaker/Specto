import AVFoundation
import MediaPlayer
import Observation
import os
import WatchKit

// MARK: - WatchPlayer

/// Plays a video's sound on the Watch itself.
///
/// The other apps play in a web view. The Watch has none, so it plays the HLS stream that
/// `YouTubeStreamResolver` finds with `AVPlayer`: the sound-only playlist, so no picture is
/// downloaded. The system's Now Playing screen (`NowPlayingView`) is its controls: play, pause,
/// skip, the Digital Crown for volume, and the output picker.
@MainActor
@Observable
final class WatchPlayer {
    enum State: Equatable {
        case idle
        case loading
        case playing
        case paused
        /// `message` says why, for the person holding the Watch (`message(for:isCharging:)`).
        /// `suggestsPhone` when Play on iPhone is the better way to hear it now
        /// (`suggestsPhone(after:)`).
        case failed(message: String, suggestsPhone: Bool)
    }

    private(set) var state: State = .idle

    /// The video being played, loaded or failed on.
    private(set) var video: YouTubeVideo?

    @ObservationIgnored private let resolver: YouTubeStreamResolver
    @ObservationIgnored private let player = AVPlayer()
    @ObservationIgnored private var stream: YouTubeDirectStream?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var timeControlObservation: NSKeyValueObservation?
    @ObservationIgnored private var itemObservation: NSKeyValueObservation?
    @ObservationIgnored private var endObserver: (any NSObjectProtocol)?
    @ObservationIgnored private let logger = DiagnosticsLogger.player

    private static let skipInterval: TimeInterval = 15

    init(resolver: YouTubeStreamResolver = YouTubeStreamResolver()) {
        self.resolver = resolver
        #if DEBUG
            // A simulator plays through the Mac's speakers; `-SpectoMuted YES` keeps a test run silent.
            self.player.isMuted = UserDefaults.standard.bool(forKey: "SpectoMuted")
        #endif
        self.timeControlObservation = self.player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in
                self?.playerStateChanged()
            }
        }
        self.endObserver = NotificationCenter.default.addObserver(
            forName: AVPlayerItem.didPlayToEndTimeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.playbackEnded()
            }
        }
        self.registerRemoteCommands()
    }

    // MARK: Commands

    /// Whether `video` is the one loaded here.
    func isCurrent(_ video: YouTubeVideo) -> Bool {
        self.video?.videoId == video.videoId
    }

    func play(_ video: YouTubeVideo) {
        if self.isCurrent(video), self.state == .paused || self.state == .playing {
            self.resume()
            return
        }
        self.loadTask?.cancel()
        self.player.replaceCurrentItem(with: nil)
        self.video = video
        self.stream = nil
        self.state = .loading
        self.logger.info("Watch player: finding a stream")
        let language = SettingsManager.shared.contentLanguage.apiLanguageCode
        self.loadTask = Task { [weak self, resolver] in
            do {
                let stream = try await resolver.resolve(videoId: video.videoId, language: language)
                guard !Task.isCancelled, let self, self.isCurrent(video) else { return }
                self.logger.info("Watch player: stream found, \(stream.audioPlaylists.count) sound-only playlists; asking for an audio output")
                try await self.activateAudioSession()
                guard !Task.isCancelled, self.isCurrent(video) else { return }
                self.logger.info("Watch player: starting")
                self.start(stream)
            } catch is CancellationError {
                // A newer video took over.
            } catch {
                guard let self, self.isCurrent(video) else { return }
                self.fail(with: error)
            }
        }
    }

    func resume() {
        guard self.player.currentItem != nil else { return }
        self.player.play()
    }

    func pause() {
        self.player.pause()
    }

    func togglePlayPause() {
        if self.player.timeControlStatus == .paused {
            self.resume()
        } else {
            self.pause()
        }
    }

    func skip(by seconds: TimeInterval) {
        guard let item = self.player.currentItem else { return }
        var target = self.player.currentTime().seconds + seconds
        if let duration = self.stream?.duration {
            target = min(target, duration)
        }
        self.seek(to: max(target, 0), in: item)
    }

    func stop() {
        self.loadTask?.cancel()
        self.player.replaceCurrentItem(with: nil)
        self.video = nil
        self.stream = nil
        self.state = .idle
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: Playback

    /// Long-form audio is what lets the Watch keep playing with the screen off.
    ///
    /// watchOS plays it through Bluetooth headphones or, on the models that allow it (watchOS 11
    /// and later), through the Watch's own speaker, but never through the speaker while the Watch
    /// is charging. With neither, activating shows the system's output picker, and fails when
    /// nothing is picked (Apple's `AVAudioSession.activate(options:completionHandler:)`).
    private func activateAudioSession() async throws {
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        let activated: Bool
        do {
            activated = try await session.activate(options: [])
        } catch {
            throw WatchPlaybackError.noAudioOutput(underlying: error)
        }
        guard activated else {
            throw WatchPlaybackError.noAudioOutput(underlying: nil)
        }
        let outputs = session.currentRoute.outputs.map(\.portType.rawValue).joined(separator: ", ")
        self.logger.info("Watch player: the sound goes to \(outputs, privacy: .public)")
    }

    private func start(_ stream: YouTubeDirectStream) {
        self.stream = stream
        let language = SettingsManager.shared.contentLanguage.languageCode
        let item = AVPlayerItem(url: stream.audioURL(preferring: language))
        self.itemObservation = item.observe(\.status) { [weak self] item, _ in
            let failure = item.status == .failed ? item.error : nil
            Task { @MainActor in
                if let failure {
                    self?.fail(with: WatchPlaybackError.stream(underlying: failure))
                }
            }
        }
        self.player.replaceCurrentItem(with: item)
        self.player.play()
        self.publishNowPlaying()
    }

    private func fail(with error: any Error) {
        let message = Self.message(for: error, isCharging: Self.isCharging)
        self.logger.error("Watch playback failed: \(message)")
        self.player.replaceCurrentItem(with: nil)
        self.state = .failed(message: message, suggestsPhone: Self.suggestsPhone(after: error))
    }

    /// Whether Play on iPhone is the better way to hear the video after `error`. The iPhone plays
    /// it in YouTube's own player, signed in, so it can play what the Watch gets no stream for,
    /// and anything else that failed on the Watch's side. A missing audio output is the exception:
    /// headphones, or taking the Watch off its charger, fix that on the Watch itself.
    static func suggestsPhone(after error: any Error) -> Bool {
        if case WatchPlaybackError.noAudioOutput = error {
            return false
        }
        return true
    }

    /// Why `error` kept a video from playing, said so that the person can tell what went wrong.
    static func message(for error: any Error, isCharging: Bool) -> String {
        switch error {
        case let YouTubeDirectStreamError.notPlayable(reason):
            return reason ?? String(localized: "This video can't be played on Apple Watch.")
        case YouTubeDirectStreamError.noStream:
            return String(localized: "YouTube offers no stream of this video that Apple Watch can play. Play it on your iPhone instead.")
        case let WatchPlaybackError.noAudioOutput(underlying):
            let advice = isCharging
                ? String(localized: "Apple Watch can't play through its speaker while it's charging. Connect Bluetooth headphones, or take it off the charger.")
                : String(localized: "No audio output was chosen. Connect Bluetooth headphones, or pick an output when Apple Watch asks.")
            guard let underlying else { return advice }
            return advice + "\n" + underlying.localizedDescription
        case let WatchPlaybackError.stream(underlying):
            return String(localized: "The stream couldn't be played: \(underlying.localizedDescription)")
        case let YTMusicError.networkError(underlying):
            return String(localized: "Couldn't reach YouTube: \(underlying.localizedDescription)")
        case let YTMusicError.apiError(_, code?):
            return String(localized: "YouTube refused the request (HTTP \(code)).")
        default:
            return String(localized: "Playback failed: \(error.localizedDescription)")
        }
    }

    /// Whether the Watch is on its charger, where watchOS keeps long-form audio off its speaker.
    private static var isCharging: Bool {
        let device = WKInterfaceDevice.current()
        let wasMonitoring = device.isBatteryMonitoringEnabled
        device.isBatteryMonitoringEnabled = true
        defer { device.isBatteryMonitoringEnabled = wasMonitoring }
        return device.batteryState == .charging || device.batteryState == .full
    }

    private func playerStateChanged() {
        guard self.player.currentItem != nil else { return }
        let newState: State = switch self.player.timeControlStatus {
        case .playing: .playing
        case .paused: .paused
        case .waitingToPlayAtSpecifiedRate: .loading
        @unknown default: self.state
        }
        if newState != self.state {
            self.logger.info("Watch player: \(String(describing: newState), privacy: .public)")
            self.state = newState
        }
        self.publishNowPlaying()
    }

    private func playbackEnded() {
        guard self.player.currentItem != nil else { return }
        self.state = .paused
        self.publishNowPlaying()
    }

    private func seek(to seconds: TimeInterval, in item: AVPlayerItem) {
        let time = CMTime(seconds: seconds, preferredTimescale: 600)
        // AVFoundation raises an exception over a seek with a completion handler on an item
        // that isn't ready to play yet, and Now Playing's buttons are there from the start.
        guard item.status == .readyToPlay else {
            self.player.seek(to: time)
            return
        }
        self.player.seek(to: time) { [weak self] _ in
            Task { @MainActor in
                self?.publishNowPlaying()
            }
        }
    }

    // MARK: Now Playing

    private func publishNowPlaying() {
        guard let video = self.video, self.player.currentItem != nil else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: self.stream?.title ?? video.title,
            MPNowPlayingInfoPropertyPlaybackRate: self.player.timeControlStatus == .playing ? 1.0 : 0.0,
            MPNowPlayingInfoPropertyMediaType: MPNowPlayingInfoMediaType.audio.rawValue,
        ]
        if let channel = self.stream?.channelName ?? video.channelName {
            info[MPMediaItemPropertyArtist] = channel
        }
        let elapsed = self.player.currentTime().seconds
        if elapsed.isFinite {
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
        }
        if let duration = self.stream?.duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if self.stream?.isLive == true {
            info[MPNowPlayingInfoPropertyIsLiveStream] = true
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func registerRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        func run(_ action: @escaping @MainActor (WatchPlayer) -> Void) -> (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus {
            { [weak self] _ in
                Task { @MainActor in
                    if let self {
                        action(self)
                    }
                }
                return .success
            }
        }
        center.playCommand.addTarget(handler: run { $0.resume() })
        center.pauseCommand.addTarget(handler: run { $0.pause() })
        center.togglePlayPauseCommand.addTarget(handler: run { $0.togglePlayPause() })
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        center.skipForwardCommand.addTarget(handler: run { $0.skip(by: Self.skipInterval) })
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: Self.skipInterval)]
        center.skipBackwardCommand.addTarget(handler: run { $0.skip(by: -Self.skipInterval) })
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime else {
                return .commandFailed
            }
            Task { @MainActor in
                if let self, let item = self.player.currentItem {
                    self.seek(to: position, in: item)
                }
            }
            return .success
        }
    }
}

// MARK: - WatchPlaybackError

/// What can go wrong on the Watch's own side of starting a video.
enum WatchPlaybackError: Error {
    /// The audio session found no output to play to and none was picked: no Bluetooth headphones,
    /// and the speaker not allowed (an older Watch, or one that is charging). `underlying` is the
    /// system's error, when it gave one.
    case noAudioOutput(underlying: (any Error)?)
    /// `AVPlayer` could not play the stream it was given.
    case stream(underlying: any Error)
}
