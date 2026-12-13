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
    /// Each step logs where the video is and whether it plays.
    ///
    /// `-SpectoCustomizePlayerBar YES` opens Customize Player Bar at launch, with no video needed.
    @MainActor
    enum IPadPlayerBarDebugLaunch {
        static func openCustomizationIfAsked() {
            guard UserDefaults.standard.bool(forKey: "SpectoCustomizePlayerBar") else { return }
            PlayerBarCustomization.shared.present(for: .video)
        }

        static func run(player: YouTubePlayerService, router: AppRouter) async {
            let defaults = UserDefaults.standard
            var steps: [Step] = []
            if let seconds = Self.times(defaults, "SpectoPutAway").first {
                steps.append(Step(seconds: seconds, name: "put away") { router.minimizeWatchPage() })
            }
            for seconds in Self.times(defaults, "SpectoPlayPause") {
                steps.append(Step(seconds: seconds, name: "play/pause") { player.playPause() })
            }
            if let seconds = Self.times(defaults, "SpectoReturnToPage").first {
                steps.append(Step(seconds: seconds, name: "return to page") { player.returnToWatchPage() })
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
                    step.action()
                    try await Task.sleep(for: .seconds(1.5))
                    DiagnosticsLogger.player.info("""
                    Test run: \(step.name, privacy: .public) at \(step.seconds, privacy: .public)s: \
                    surface \(String(describing: player.surfaceLocation), privacy: .public), \
                    playing \(player.isPlaying, privacy: .public), \
                    bar \(PlayerBarPlace.shared.hasPlayerBar, privacy: .public)
                    """)
                }
            } catch {
                return
            }
        }

        private struct Step {
            let seconds: Double
            let name: String
            let action: () -> Void
        }

        private static func times(_ defaults: UserDefaults, _ key: String) -> [Double] {
            (defaults.string(forKey: key) ?? "")
                .split(separator: ",")
                .compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        }
    }
#endif
