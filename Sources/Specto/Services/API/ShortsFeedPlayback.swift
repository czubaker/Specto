#if !os(watchOS)
    import Foundation

    // MARK: - ShortsFeedPlayback

    /// The Shorts feed that is on screen, for what the player asks of it: a short that ends plays
    /// again, Next is the feed's next short, and a short the player moves on to (Next, Previous) is
    /// shown by the feed where it stands, where any other video would open its own page.
    ///
    /// The feed's page (`ShortsScreen`) says when it is on screen and with which shorts. A short on
    /// its own page, or in the mini player, is a video like any other.
    @MainActor
    final class ShortsFeedPlayback {
        static let shared = ShortsFeedPlayback()

        /// Whose shorts these are: two pages can show a feed (the tab, and the page pushed from
        /// You), and the one that leaves must not take away what the other just said.
        private var feed: ObjectIdentifier?
        private var shorts: [YouTubeVideo] = []

        /// A video's page lies over the tabs, and so over the feed (`RootView` says so).
        var isCovered = false

        /// YouTube has sent a short's watch page to its Shorts page since the app started, or since
        /// the account changed (`ShortsPageRedirect`): the feed's shorts start signed out at once.
        var playsSignedOut = false

        private init() {}

        /// The feed's page is on screen with these shorts.
        func show(_ shorts: [YouTubeVideo], of feed: ObjectIdentifier) {
            self.feed = feed
            self.shorts = shorts
        }

        /// The feed's page left the screen.
        func leave(_ feed: ObjectIdentifier) {
            guard self.feed == feed else { return }
            self.feed = nil
            self.shorts = []
        }

        /// Whether the feed on screen is where this video plays: it is one of the feed's shorts, and
        /// the player has it in place (and not in the mini player, or on a video's page).
        func plays(_ videoId: String?, in player: YouTubePlayerService) -> Bool {
            guard let videoId, !self.isCovered, player.surfaceLocation == .inline else { return false }
            return self.shorts.contains { $0.videoId == videoId }
        }

        /// A short that played to its end in the feed plays again, before the queue or Autoplay
        /// would follow it with a video of another kind. Returns whether it will.
        func repeatAfterFinish(of videoId: String, player: YouTubePlayerService) -> Bool {
            guard self.plays(videoId, in: player) else { return false }
            // "When this video ends" is the sleep timer's end, not another round.
            guard SleepTimer.shared.setting != .endOfItem else { return false }
            let delay = player.queueAdvanceDelay
            Task { @MainActor in
                // A moment later, as the queue's own next video comes: the finish settles first.
                try? await Task.sleep(for: delay)
                // Left alone if something else was started meanwhile, or Play was pressed.
                guard player.currentVideo?.videoId == videoId, !player.isPlaying, self.plays(videoId, in: player) else { return }
                // Play after the end starts it over.
                player.resume()
            }
            return true
        }

        /// Next with nothing queued, while a short plays in the feed: the feed's next short, which
        /// the feed's page then moves to. At the feed's end Next does nothing. Returns whether Next
        /// was the feed's to answer; otherwise the player looks for a related video.
        func skipForward(_ player: YouTubePlayerService) -> Bool {
            guard let current = player.currentVideo?.videoId, self.plays(current, in: player),
                  let index = self.shorts.firstIndex(where: { $0.videoId == current })
            else { return false }
            if self.shorts.indices.contains(index + 1) {
                player.advance(to: self.shorts[index + 1])
            }
            return true
        }
    }

    // MARK: - ShortsPageRedirect

    /// What follows when YouTube sends a video's watch page to its Shorts page.
    ///
    /// For a signed-in viewer YouTube answers the watch address of a short with a redirect to
    /// `/shorts/<id>`: every form of the address, whatever browser the request names, and only with
    /// the account's cookies (measured on an iPhone, 2026-12-11; docs/mobile.md). The Shorts page is
    /// not one the web player can drive, the player refuses it, and the short stood still with a
    /// play mark that did nothing. Without the cookies YouTube gives the watch page itself, so the
    /// video starts again in the store that keeps none, as a signed-out viewer's videos play.
    ///
    /// The price: YouTube counts nothing the account watched this way, and a short it shows only
    /// to a signed-in viewer does not start. Likes, comments and the feed itself are the account's
    /// as before; they do not go through the page.
    @MainActor
    enum ShortsPageRedirect {
        static func playSignedOut(videoId: String, player: YouTubePlayerService) {
            ShortsFeedPlayback.shared.playsSignedOut = true
            DiagnosticsLogger.player.info("YouTube sent the watch page to its Shorts page; the video plays signed out")
            Task { @MainActor in
                // The refused load is reported a moment after it is refused, and leaves the video
                // paused and no longer loading. The new start comes after that: before it, it would
                // be taken for the load that failed.
                for _ in 0 ..< 100 where player.isPlaybackLoading && player.currentVideo?.videoId == videoId {
                    try? await Task.sleep(for: .milliseconds(20))
                }
                guard player.currentVideo?.videoId == videoId else { return }
                player.reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: true)
                player.resume()
            }
        }
    }
#endif
