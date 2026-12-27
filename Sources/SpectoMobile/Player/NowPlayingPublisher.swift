import Foundation
import MediaPlayer
import UIKit

/// Tells the system what is playing and takes its commands: the lock screen, Control Center, the
/// Dynamic Island, headphones' buttons, CarPlay.
///
/// Used while Specto's own player plays, a video or a song. YouTube's web player publishes its own
/// through WebKit, so this is switched off while that one plays; two publishers would answer every
/// press twice.
@MainActor
final class NowPlayingPublisher {
    static let shared = NowPlayingPublisher()

    struct Content: Equatable {
        var title: String
        var artist: String?
        var artworkURL: URL?
        /// Nil for a live stream.
        var duration: Double?
        var elapsed: Double
        /// 0 while paused.
        var rate: Double

        /// Where the system's clock is, `seconds` after it was given this content.
        func position(after seconds: TimeInterval) -> Double {
            self.elapsed + seconds * self.rate
        }

        /// Whether the system, given this content `seconds` ago, shows `current` by now without
        /// being told. A live stream has no time line there, so its position doesn't count.
        func shows(_ current: Content, after seconds: TimeInterval) -> Bool {
            var expected = self
            expected.elapsed = current.elapsed
            return expected == current
                && (current.duration == nil || abs(self.position(after: seconds) - current.elapsed) < 2)
        }
    }

    struct Handlers {
        var play: () -> Void
        var pause: () -> Void
        var toggle: () -> Void
        var seek: (Double) -> Void
        /// Seconds forward (or back, when negative). Nil shows Next and Previous instead.
        var skip: ((Double) -> Void)?
        var next: (() -> Void)?
        var previous: (() -> Void)?
    }

    private var handlers: Handlers?
    private var targets: [(MPRemoteCommand, Any)] = []
    private var content: Content?
    /// When `content` was the player's.
    private var contentDate = Date.distantPast
    private var artwork: (url: URL, artwork: MPMediaItemArtwork)?
    private var artworkTask: Task<Void, Never>?

    /// Starts answering the system's commands with `handlers`.
    func activate(_ handlers: Handlers) {
        self.deactivateCommands()
        self.handlers = handlers
        let center = MPRemoteCommandCenter.shared()

        self.add(center.playCommand) { [weak self] _ in self?.handlers?.play() }
        self.add(center.pauseCommand) { [weak self] _ in self?.handlers?.pause() }
        self.add(center.togglePlayPauseCommand) { [weak self] _ in self?.handlers?.toggle() }
        self.add(center.changePlaybackPositionCommand) { [weak self] event in
            if let position = (event as? MPChangePlaybackPositionCommandEvent)?.positionTime {
                self?.handlers?.seek(position)
            }
        }
        if handlers.skip != nil {
            center.skipForwardCommand.preferredIntervals = [10]
            center.skipBackwardCommand.preferredIntervals = [10]
            self.add(center.skipForwardCommand) { [weak self] event in
                self?.handlers?.skip?((event as? MPSkipIntervalCommandEvent)?.interval ?? 10)
            }
            self.add(center.skipBackwardCommand) { [weak self] event in
                self?.handlers?.skip?(-((event as? MPSkipIntervalCommandEvent)?.interval ?? 10))
            }
        }
        // Headphones' double and triple press arrive as these two whether or not they are shown.
        if handlers.next != nil {
            self.add(center.nextTrackCommand) { [weak self] _ in self?.handlers?.next?() }
        }
        if handlers.previous != nil {
            self.add(center.previousTrackCommand) { [weak self] _ in self?.handlers?.previous?() }
        }
    }

    /// Stops answering and clears what the system shows.
    func deactivate() {
        self.deactivateCommands()
        self.content = nil
        self.artworkTask?.cancel()
        self.artworkTask = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    var isActive: Bool {
        self.handlers != nil
    }

    func update(_ content: Content) {
        guard self.handlers != nil else { return }
        // The system counts the seconds itself from the last elapsed time and rate, so a new
        // report is only needed when something else changes or the clock jumps. Now and then all
        // the same: the web player, closing late, might take away what is shown.
        let now = Date()
        let seconds = now.timeIntervalSince(self.contentDate)
        if let previous = self.content, seconds < 30, previous.shows(content, after: seconds) {
            return
        }
        self.content = content
        self.contentDate = now
        self.publish()
        self.loadArtworkIfNeeded(content.artworkURL)
    }

    private func publish() {
        guard let content = self.content else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: content.title,
            // The artwork comes some time after the rest.
            MPNowPlayingInfoPropertyElapsedPlaybackTime: content.position(after: Date().timeIntervalSince(self.contentDate)),
            MPNowPlayingInfoPropertyPlaybackRate: content.rate,
            MPNowPlayingInfoPropertyDefaultPlaybackRate: 1.0,
            MPNowPlayingInfoPropertyIsLiveStream: content.duration == nil,
        ]
        if let artist = content.artist {
            info[MPMediaItemPropertyArtist] = artist
        }
        if let duration = content.duration {
            info[MPMediaItemPropertyPlaybackDuration] = duration
        }
        if let artwork = self.artwork, artwork.url == content.artworkURL {
            info[MPMediaItemPropertyArtwork] = artwork.artwork
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func loadArtworkIfNeeded(_ url: URL?) {
        guard let url, self.artwork?.url != url else { return }
        self.artworkTask?.cancel()
        self.artworkTask = Task { [weak self] in
            guard let image = await ImageCache.shared.image(for: url, targetSize: nil), !Task.isCancelled else { return }
            guard let self, self.content?.artworkURL == url else { return }
            self.artwork = (url, Self.makeArtwork(image))
            self.publish()
        }
    }

    /// The system calls the artwork's handler off the main thread, so it is made outside the main actor.
    nonisolated static func makeArtwork(_ image: UIImage) -> MPMediaItemArtwork {
        MPMediaItemArtwork(boundsSize: image.size) { _ in image }
    }

    private func add(_ command: MPRemoteCommand, _ action: @escaping (MPRemoteCommandEvent) -> Void) {
        command.isEnabled = true
        let target = command.addTarget { event in
            action(event)
            return .success
        }
        self.targets.append((command, target))
    }

    private func deactivateCommands() {
        for (command, target) in self.targets {
            command.removeTarget(target)
        }
        self.targets = []
        self.handlers = nil
    }
}
