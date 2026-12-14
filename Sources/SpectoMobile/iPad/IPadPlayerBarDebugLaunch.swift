#if DEBUG
    import Foundation

    // MARK: - IPadPlayerBarDebugLaunch

    /// Launch arguments for checking the player bar on an iPad nobody taps (docs/mobile.md). Each
    /// is the seconds after the video first plays:
    ///
    /// - `-SpectoPutAway <seconds>` puts the video's page away, as its Minimize button does.
    /// - `-SpectoPlayPause <seconds>[,<seconds>…]` presses the bar's Play/Pause, once at each time.
    /// - `-SpectoReturnToPage <seconds>` takes the video back to its page, as a tap on the bar's
    ///   video does.
    ///
    /// - `-SpectoOpenBarMenu <seconds>:<n>[,<seconds>:<n>…]` opens the bar's `n`th menu from the
    ///   right (1 is the rightmost) as a tap on it does, and closes it six seconds later.
    /// - `-SpectoCustomizeAt <seconds>` opens Customize Player Bar, and closes it six seconds later.
    /// - `-SpectoScrollToEnd <seconds>` scrolls the page's lists to their ends, twice, two seconds
    ///   apart, and logs how far each one keeps its content from the bottom.
    /// - `-SpectoFullScreen <seconds>` opens full screen, and leaves it twelve seconds later.
    /// - `-SpectoNarrowAt <seconds>` makes the window as one too narrow for the bar, and wide
    ///   again twelve seconds later, as a window resized in Split View or Stage Manager is.
    /// - `-SpectoTabFromPage <seconds>` picks Subscriptions in the top bar, as a tap on it over the
    ///   video's page does.
    ///
    /// - `-SpectoLiveTrace <seconds>` follows a live stream: every second it logs which player has
    ///   it, the bar's position and length, and the own player's place in the stream; at
    ///   `seconds` it does what a tap on the bar's Live does, and follows for twenty more.
    ///
    /// - `-SpectoSlowPage <times>` runs the page's way up from the bar and its way down that many
    ///   times slower, after a still moment at the start, for screenshots of the way
    ///   (`WatchPageDrag`).
    ///
    /// - `-SpectoArrivalWait <milliseconds>` is how long the page stands on the bar's picture before
    ///   it grows (`WatchPageDrag.arrivalWait`); 0 for none, as on the iPhone.
    ///
    /// Each step logs where the video is and whether it plays. Putting the page away and taking
    /// the video back also log the next three seconds, every 0.15 s.
    ///
    /// `-SpectoCustomizePlayerBar YES` opens Customize Player Bar at launch, with no video needed;
    /// `-SpectoCustomizeTabs YES` opens it on its Tabs page.
    @MainActor
    enum IPadPlayerBarDebugLaunch {
        static func openCustomizationIfAsked() {
            if UserDefaults.standard.bool(forKey: "SpectoCustomizeTabs") {
                PlayerBarCustomization.shared.present(for: .video, page: .tabs)
                return
            }
            guard UserDefaults.standard.bool(forKey: "SpectoCustomizePlayerBar") else { return }
            PlayerBarCustomization.shared.present(for: .video)
        }

        static func run(player: YouTubePlayerService, router: AppRouter) async {
            let defaults = UserDefaults.standard
            var steps: [Step] = []
            if let seconds = Self.times(defaults, "SpectoPutAway").first {
                steps.append(Step(seconds: seconds, name: "put away") {
                    router.minimizeWatchPage()
                    await Self.watch(player, "put away")
                })
            }
            for seconds in Self.times(defaults, "SpectoPlayPause") {
                steps.append(Step(seconds: seconds, name: "play/pause") { player.playPause() })
            }
            if let seconds = Self.times(defaults, "SpectoReturnToPage").first {
                steps.append(Step(seconds: seconds, name: "return to page") {
                    player.returnToWatchPage()
                    await Self.watch(player, "return to page")
                })
            }
            if let seconds = Self.times(defaults, "SpectoScrollToEnd").first {
                // Twice: a lazy list grows as it is scrolled.
                for (offset, name) in [(0.0, "scroll to end"), (2.0, "scroll to end again")] {
                    steps.append(Step(seconds: seconds + offset, name: name) {
                        DiagnosticsLogger.player.info("Test run: \(IPadBarMenuOpener.scrollToEnd(), privacy: .public)")
                    })
                }
            }
            if let seconds = Self.times(defaults, "SpectoFullScreen").first {
                steps.append(Step(seconds: seconds, name: "full screen") {
                    YouTubeVideoWindowController.shared.setFullScreen(true, for: player)
                })
                steps.append(Step(seconds: seconds + 12, name: "full screen done") {
                    YouTubeVideoWindowController.shared.setFullScreen(false, for: player)
                })
            }
            if let seconds = Self.times(defaults, "SpectoNarrowAt").first {
                steps.append(Step(seconds: seconds, name: "narrow") {
                    PlayerBarPlace.shared.update(hasPlayerBar: false, player: player)
                })
                steps.append(Step(seconds: seconds + 12, name: "wide") {
                    PlayerBarPlace.shared.update(hasPlayerBar: true, player: player)
                })
            }
            if let seconds = Self.times(defaults, "SpectoTabFromPage").first {
                steps.append(Step(seconds: seconds, name: "tab from page") {
                    IPadWindowTabs.select(AppTab(youtube: .subscriptions), router: router)
                    await Self.watch(player, "tab from page")
                    DiagnosticsLogger.player.info("""
                    Test run: page \(router.isWatchPagePresented, privacy: .public), \
                    tab \(String(describing: router.selectedTab), privacy: .public)
                    """)
                })
            }
            for (seconds, place) in Self.menus(defaults, "SpectoOpenBarMenu") {
                steps.append(Step(seconds: seconds, name: "open menu \(place)") {
                    let outcome = await IPadBarMenuOpener.open(fromRight: Int(place) ?? 1)
                    DiagnosticsLogger.player.info("Test run: \(outcome, privacy: .public)")
                })
                steps.append(Step(seconds: seconds + 6, name: "close menu \(place)") {
                    DiagnosticsLogger.player.info("Test run: \(IPadBarMenuOpener.closeMenus(), privacy: .public)")
                })
            }
            if let seconds = Self.times(defaults, "SpectoCustomizeAt").first {
                steps.append(Step(seconds: seconds, name: "customize") {
                    PlayerBarCustomization.shared.present(for: .video)
                })
                steps.append(Step(seconds: seconds + 6, name: "customize done") {
                    PlayerBarCustomization.shared.isPresented = false
                })
            }
            if let seconds = Self.times(defaults, "SpectoLiveTrace").first {
                steps.append(Step(seconds: 0, name: "live trace") {
                    Task { await Self.traceLive(player, tapLiveAt: seconds) }
                })
            }
            guard !steps.isEmpty else { return }

            // Each wait ends the run if the view's task is cancelled: a step must never fire early.
            do {
                while !player.isPlaying || player.progress < 1 {
                    try await Task.sleep(for: .milliseconds(500))
                }
                let start = ContinuousClock.now
                for step in steps.sorted(by: { $0.seconds < $1.seconds }) {
                    try await Task.sleep(until: start + .seconds(step.seconds))
                    await step.action()
                    try await Task.sleep(for: .seconds(1.5))
                    DiagnosticsLogger.player.info("""
                    Test run: \(step.name, privacy: .public) at \(step.seconds, privacy: .public)s: \
                    surface \(String(describing: player.surfaceLocation), privacy: .public), \
                    playing \(player.isPlaying, privacy: .public) at \(Int(player.progress), privacy: .public)s, \
                    bar \(PlayerBarPlace.shared.hasPlayerBar, privacy: .public)
                    """)
                }
            } catch {
                return
            }
        }

        /// Where the video is, every 0.15 s for three seconds: a pause or a reload shows as a
        /// position that stops or a load.
        private static func watch(_ player: YouTubePlayerService, _ name: String) async {
            var samples: [String] = []
            for _ in 0 ..< 20 {
                guard await (try? Task.sleep(for: .milliseconds(150))) != nil else { return }
                samples.append(String(
                    format: "%@%.2f%@",
                    player.isPlaying ? "" : "paused ",
                    player.progress,
                    player.isPlaybackLoading ? " loading" : ""
                ))
            }
            DiagnosticsLogger.player.info("""
            Test run: after \(name, privacy: .public), \(String(describing: player.surfaceLocation), privacy: .public): \
            \(samples.joined(separator: ", "), privacy: .public)
            """)
        }

        /// A line in the log for a run with one of these arguments, and nothing without: where
        /// the page's way up and down is worth following (`AppRouter`, `WatchPageDrag`).
        static func note(_ text: @autoclosure () -> String) {
            let defaults = UserDefaults.standard
            guard defaults.string(forKey: "SpectoReturnToPage") != nil || defaults.string(forKey: "SpectoPutAway") != nil
            else { return }
            let line = text()
            DiagnosticsLogger.player.info("Test run: \(line, privacy: .public)")
        }

        /// One line a second about a live stream, with the Live tap at `tapLiveAt`.
        private static func traceLive(_ player: YouTubePlayerService, tapLiveAt: Double) async {
            let total = Int(tapLiveAt) + 20
            for second in 0 ... total {
                if second == Int(tapLiveAt) {
                    DiagnosticsLogger.player.info("Test run: live tap, window \(player.duration, privacy: .public)")
                    player.seekToLiveHead()
                }
                let controller = MobilePlaybackController.shared
                var own = NativeVideoPlayer.shared.liveTrace
                if controller.engine == .web {
                    let page = try? await controller.webView?.evaluateJavaScript(Self.livePageScript)
                    own = page as? String ?? "web, no answer"
                }
                DiagnosticsLogger.player.info("""
                Test run: live \(second, privacy: .public)s: \(String(describing: controller.engine), privacy: .public), \
                bar \(player.progress, privacy: .public) of \(player.duration, privacy: .public), \
                seekable \(player.isLiveSeekable, privacy: .public), playing \(player.isPlaying, privacy: .public), \
                loading \(player.isPlaybackLoading, privacy: .public); own \(own, privacy: .public)
                """)
                guard await (try? Task.sleep(for: .seconds(1))) != nil else { return }
            }
        }

        /// Every reading of a live stream's place the page has: the media element's, YouTube's
        /// player's, and what the observer made of them.
        private static let livePageScript = """
        (function() {
            const n = (x) => typeof x === 'number' && isFinite(x) ? x.toFixed(1) : String(x);
            const video = document.querySelector('#movie_player video') || document.querySelector('video');
            const player = document.getElementById('movie_player');
            const call = (name) => {
                try { return player && typeof player[name] === 'function' ? player[name]() : 'none'; } catch (e) { return 'error'; }
            };
            const state = call('getProgressState');
            const ranges = video && video.seekable ? video.seekable.length : 0;
            return 'web: element ' + (video ? n(video.currentTime) : 'none')
                + ' in ' + (ranges ? n(video.seekable.start(0)) + '-' + n(video.seekable.end(ranges - 1)) : 'no range')
                + '; player ' + (state && typeof state === 'object'
                    ? n(state.current) + ' in ' + n(state.seekableStart) + '-' + n(state.seekableEnd)
                        + ', duration ' + n(state.duration) + ', at head ' + String(state.isAtLiveHead)
                    : String(state))
                + ', isAtLiveHead() ' + String(call('isAtLiveHead'))
                + ', getCurrentTime ' + n(call('getCurrentTime')) + ', getDuration ' + n(call('getDuration'))
                + ', reference ' + n(call('getMediaReferenceTime'))
                + ', state ' + (state && typeof state === 'object' ? JSON.stringify(state) : 'none')
                + ', has seekToLiveHead ' + String(!!player && typeof player.seekToLiveHead === 'function')
                + '; window ' + n(window.__spectoLiveWindowStart) + '-' + n(window.__spectoLiveWindowEnd);
        })();
        """

        private struct Step {
            let seconds: Double
            let name: String
            let action: @MainActor () async -> Void
        }

        /// `<seconds>:<value>` pairs, comma separated.
        private static func menus(_ defaults: UserDefaults, _ key: String) -> [(Double, String)] {
            (defaults.string(forKey: key) ?? "")
                .split(separator: ",")
                .compactMap { pair in
                    let parts = pair.split(separator: ":", maxSplits: 1)
                    guard parts.count == 2, let seconds = Double(parts[0].trimmingCharacters(in: .whitespaces)) else {
                        return nil
                    }
                    return (seconds, parts[1].trimmingCharacters(in: .whitespaces))
                }
        }

        private static func times(_ defaults: UserDefaults, _ key: String) -> [Double] {
            (defaults.string(forKey: key) ?? "")
                .split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }
    }
#endif
