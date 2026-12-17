#if !os(watchOS)
    import Foundation
    import Observation

    // MARK: - SignedOutWatchReporter

    /// Tells YouTube what a signed-in viewer watched where the account's cookies are not.
    ///
    /// A signed-in viewer's shorts play in the store that keeps no cookies (ADR-0080): YouTube's
    /// page there counts them for nobody, and they were missing from the account's watch history.
    /// So the app says it for the page, through the API, as YouTube's own player would: that the
    /// video began, once it has really played for a moment, and how far it got, once it is left.
    ///
    /// Specto's own player plays without the account too (`YouTubeStreamResolver` asks YouTube
    /// signed out), and what it plays was missing from the history the same way. So two players are
    /// watched, and only while an account is signed in: the own player, whatever it plays, and the
    /// web player while its store keeps no cookies (a short, today). The web player with the
    /// account's cookies is left alone: YouTube's page there reports for itself.
    @MainActor
    final class SignedOutWatchReporter {
        /// One video being watched this way.
        private struct Watch {
            let videoId: String
            let accountGeneration: UInt64
            /// The seconds it has really played, by the clock. Its position would not say: a short
            /// goes round, a live stream's position is its place in the part that can be wound back,
            /// and a seek skips what was not seen.
            var played: Double = 0
            /// When it was last seen playing (`systemUptime`), while it still plays.
            var playingSince: TimeInterval?
            var length: Double = 0
            var isLive = false
            /// The report that it began, sent once it has played `secondsBeforeItCounts`.
            var beginning: Task<YouTubeWatchReport?, Never>?

            /// The most that counts between two looks at a playing video. A playing video says where
            /// it is several times a second; a longer silence means the app was put away, not that
            /// the video played on.
            static let longestStretch = 10.0

            /// What it has played until `now`, the stretch it is playing included.
            func played(until now: TimeInterval) -> Double {
                guard let playingSince else { return self.played }
                return self.played + min(max(now - playingSince, 0), Self.longestStretch)
            }
        }

        /// A video counts as watched once it has played this long: one that only flashed by while
        /// the feed was swiped is not in the history.
        private static let secondsBeforeItCounts = 1.0

        private let player: YouTubePlayerService
        private let auth: AuthService
        private let client: any YouTubeClientProtocol
        #if os(iOS)
            private let controller = MobilePlaybackController.shared
        #endif
        private let logger = DiagnosticsLogger.player
        private var watch: Watch?

        init(player: YouTubePlayerService, auth: AuthService, client: any YouTubeClientProtocol) {
            self.player = player
            self.auth = auth
            self.client = client
            self.observe()
        }

        /// Looks again whenever anything it looked at changes.
        private func observe() {
            withObservationTracking {
                self.note()
            } onChange: { [weak self] in
                Task { @MainActor in
                    self?.observe()
                }
            }
        }

        private var playsWithoutTheAccount: Bool {
            guard self.auth.hasPersonalAccount else { return false }
            #if os(iOS)
                switch self.controller.engine {
                case .own: return true
                case .web: return self.controller.usesCookieFreeDataStore
                }
            #else
                // The Mac has only YouTube's web player: without the account, it is the store that
                // keeps no cookies (a short YouTube sent to its Shorts page, ADR-0084).
                return self.player.playsInCookieFreeDataStore
            #endif
        }

        private func note() {
            let videoId = self.playsWithoutTheAccount ? self.player.currentVideo?.videoId : nil
            let accountGeneration = self.auth.accountIdentityGeneration
            if self.watch?.videoId != videoId || self.watch?.accountGeneration != accountGeneration {
                self.finish()
                self.watch = videoId.map { Watch(videoId: $0, accountGeneration: accountGeneration) }
            }
            // The position is read only while there is something to report: it changes several
            // times a second, and each change brings this here again.
            guard var watch = self.watch else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let isPlaying = self.player.isPlaying && !self.player.isShowingAd && !self.player.isPlaybackLoading
                && self.player.progress > 0
            watch.played = watch.played(until: now)
            watch.playingSince = isPlaying ? now : nil
            if isPlaying {
                watch.length = self.player.duration
                watch.isLive = watch.isLive || self.player.currentVideo?.isLive == true
            }
            if isPlaying, watch.beginning == nil, watch.played >= Self.secondsBeforeItCounts {
                watch.beginning = Task { [client, logger, videoId = watch.videoId] in
                    do {
                        let report = try await client.beginWatchReport(videoId: videoId)
                        logger.info("Watch report: \(report == nil ? "nothing to report" : "playback reported", privacy: .public)")
                        return report
                    } catch {
                        logger.info("Watch report: playback not reported (\(String(describing: type(of: error)), privacy: .public))")
                        return nil
                    }
                }
            }
            self.watch = watch
        }

        /// The video is left, or the account is: what was begun is told how far it got.
        private func finish() {
            guard let watch = self.watch, let beginning = watch.beginning else { return }
            let played = watch.played(until: ProcessInfo.processInfo.systemUptime)
            // A short that went round has played whole. A live stream's length is only the part
            // that can be wound back.
            let seconds = watch.length > 0 && !watch.isLive ? min(played, watch.length) : played
            Task { [client, logger] in
                guard let report = await beginning.value else { return }
                do {
                    try await client.finishWatchReport(report, seconds: seconds)
                    logger.info("Watch report: \(Int(seconds)) s watched reported")
                } catch {
                    logger.info("Watch report: watch time not reported (\(String(describing: type(of: error)), privacy: .public))")
                }
            }
        }
    }
#endif
