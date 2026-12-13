import Foundation

// MARK: - UnloadablePlayerPage

/// One of the two players (YouTube Music, YouTube), as
/// ``PausedPlayerUnloader`` sees it: whether it plays, and whether its web
/// page could be freed now.
@MainActor
protocol UnloadablePlayerPage: AnyObject {
    /// Whether this player is playing now.
    var isPlayingForPageUnload: Bool { get }

    /// Whether this player's page may be freed now: it holds a page, is
    /// paused with nothing loading, and shows nothing on screen.
    var canUnloadPausedPage: Bool { get }

    /// Frees the page, remembering what was paused and where, so pressing
    /// play loads it again there (ADR-0074).
    func unloadPausedPage()
}

// MARK: - PausedPlayerUnloader

/// Frees the paused player's web page once the other player has been playing
/// for a while (ADR-0074).
///
/// Starting one player pauses the other (``PlaybackArbiter``), but the paused
/// page stays loaded: about 630 MB for a YouTube watch page, about 315 MB for
/// YouTube Music. After ``defaultDelay`` of the other player playing while
/// the paused one stays off screen, its page goes; pressing play, or showing
/// its video again, loads it back where it was.
@MainActor
final class PausedPlayerUnloader {
    /// How long the other player has to play before the paused page goes.
    static let defaultDelay: Duration = .seconds(180)

    /// How often the unloader looks again while a player plays, to notice
    /// what sends no event, such as a window being hidden.
    static let defaultCheckInterval: Duration = .seconds(30)

    private let music: any UnloadablePlayerPage
    private let video: any UnloadablePlayerPage
    private let delay: Duration
    private let checkInterval: Duration
    private let sleep: @MainActor (Duration) async -> Void

    /// The player whose page waits to be freed, and since when it has.
    private(set) var candidate: AppSource?
    private var candidateSince: ContinuousClock.Instant?
    private var checkTask: Task<Void, Never>?

    private let logger = DiagnosticsLogger.player

    init(
        music: any UnloadablePlayerPage,
        video: any UnloadablePlayerPage,
        delay: Duration = PausedPlayerUnloader.defaultDelay,
        checkInterval: Duration = PausedPlayerUnloader.defaultCheckInterval,
        sleep: @escaping @MainActor (Duration) async -> Void = { duration in
            try? await Task.sleep(for: duration)
        }
    ) {
        self.music = music
        self.video = video
        self.delay = delay
        self.checkInterval = checkInterval
        self.sleep = sleep
    }

    /// The player whose page may be freed: the paused one, while the other
    /// plays.
    nonisolated static func pageToUnload(
        isMusicPlaying: Bool,
        isVideoPlaying: Bool,
        canUnloadMusic: Bool,
        canUnloadVideo: Bool
    ) -> AppSource? {
        if isMusicPlaying, !isVideoPlaying, canUnloadVideo {
            return .video
        }
        if isVideoPlaying, !isMusicPlaying, canUnloadMusic {
            return .music
        }
        return nil
    }

    /// Looks at both players again. Call when either starts or stops playing,
    /// or when the video moves; a periodic check covers the rest while one
    /// plays.
    func evaluate(now: ContinuousClock.Instant = .now) {
        let next = Self.pageToUnload(
            isMusicPlaying: self.music.isPlayingForPageUnload,
            isVideoPlaying: self.video.isPlayingForPageUnload,
            canUnloadMusic: self.music.canUnloadPausedPage,
            canUnloadVideo: self.video.canUnloadPausedPage
        )
        if next != self.candidate {
            self.candidate = next
            self.candidateSince = next == nil ? nil : now
        }
        if let candidate = self.candidate,
           let candidateSince = self.candidateSince,
           now - candidateSince >= self.delay
        {
            self.logger.info("Freeing the paused \(candidate.rawValue, privacy: .public) page while the other player plays")
            self.page(for: candidate).unloadPausedPage()
            self.candidate = nil
            self.candidateSince = nil
        }
        self.updatePeriodicCheck()
    }

    /// Stops the periodic check.
    func cancel() {
        self.checkTask?.cancel()
        self.checkTask = nil
    }

    private func page(for source: AppSource) -> any UnloadablePlayerPage {
        source == .music ? self.music : self.video
    }

    /// Keeps a periodic check running while either player plays, since a
    /// page can only become a candidate then.
    private func updatePeriodicCheck() {
        guard self.music.isPlayingForPageUnload || self.video.isPlayingForPageUnload else {
            self.cancel()
            return
        }
        guard self.checkTask == nil else { return }
        let interval = self.checkInterval
        let sleep = self.sleep
        self.checkTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                await sleep(interval)
                guard !Task.isCancelled, let self else { return }
                self.evaluate()
            }
        }
    }
}

// MARK: - MusicPlayerPage

// The YouTube Music player of the Mac; the iPhone and iPad free no page.
#if os(macOS)
    /// The YouTube Music player's page: ``PlayerService`` with the WebView that
    /// plays for it.
    @MainActor
    final class MusicPlayerPage: UnloadablePlayerPage {
        private let playerService: PlayerService
        private let host: SingletonPlayerWebView

        init(playerService: PlayerService, host: SingletonPlayerWebView = .shared) {
            self.playerService = playerService
            self.host = host
        }

        var isPlayingForPageUnload: Bool {
            self.playerService.isPlaying
        }

        var canUnloadPausedPage: Bool {
            self.playerService.canUnloadPausedPlaybackPage(hasPage: self.host.webView != nil)
        }

        func unloadPausedPage() {
            guard self.canUnloadPausedPage else { return }
            self.playerService.prepareForPlaybackPageUnload()
            self.host.unloadPage()
        }
    }
#endif
