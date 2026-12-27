import SwiftUI
import WebKit

// MARK: - SpectoMobileApp

/// Specto for iPhone and iPad.
@main
struct SpectoMobileApp: App {
    @UIApplicationDelegateAdaptor(OrientationDelegate.self) private var orientationDelegate
    @State private var services: AppServices
    @State private var router: AppRouter
    @State private var settings = SettingsManager.shared

    init() {
        #if DEBUG
            // A test run without a connection: before anything makes a request.
            DebugOfflineMode.startIfAsked()
        #endif
        // Lets the language picked in Settings override the system's, as on the Mac.
        Bundle.enableAppLocalizationOverride()
        let services = AppServices()
        let router = AppRouter()
        self._services = State(initialValue: services)
        self._router = State(initialValue: router)
        // The Watch's "Play on iPhone". Set up here and not with the window: a request from the
        // Watch launches Specto in the background when it isn't running, and then no window is
        // made until someone opens it.
        WatchPlayRequest.connect(services: services, router: router)
        // The cookie backup is written before iOS can end the app off screen.
        CookieBackupOnLeave.start(webKit: services.webKit)
        if UIDevice.current.userInterfaceIdiom == .pad {
            // For the playback keys of the iPad's menu bar (`IPadCommands`).
            IPadTextInputFocus.shared.startMonitoring()
        }
        // Share on an iPad's player bar saved before it was standard there.
        SettingsManager.shared.addShareToSavedPlayerBarOnce()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(self.services)
                .environment(self.services.auth)
                .environment(self.services.account)
                .environment(self.services.webKit)
                .environment(self.services.player)
                .environment(self.router)
                .environment(\.locale, self.settings.contentLanguage.locale)
                .tint(self.settings.accentColor)
                .onOpenURL { url in
                    self.router.open(url: url, player: self.services.player, auth: self.services.auth)
                }
                .task {
                    // Picture in Picture's "back to the app" button shows the video's page again.
                    NativeVideoPlayer.shared.onRestoreInterface = { [router, services] in
                        if let video = services.player.currentVideo, !router.isShowing(videoId: video.videoId) {
                            router.open(video: video, followsPlayer: true)
                        }
                    }
                    #if DEBUG
                        await MobileDebugLaunch.run(router: self.router, player: self.services.player, auth: self.services.auth)
                    #endif
                }
        }
        .commands {
            IPadCommands(router: self.router, player: self.services.player)
        }
    }
}

#if DEBUG
    /// What a test run in a simulator can ask for at launch, where nothing can tap for it:
    ///
    /// - `-SpectoOpenVideo <videoId>` opens a video's page, `-SpectoOpenDelay <seconds>` that much
    ///   later than usual. `-SpectoOpenSong <videoId>` plays it as a song instead, as a tap in
    ///   one of YouTube Music's lists does. `-SpectoOpenShorts YES` opens the Shorts feed.
    /// - `-SpectoPictureInPicture <seconds>` asks for Picture in Picture that long after the
    ///   video starts playing.
    /// - `-SpectoQuality <level>` asks the player for a picture quality ("medium" is 360p), and
    ///   `-SpectoTracePlayer YES` logs every few seconds what the player and its page are doing.
    /// - `-SpectoTraceAdBlocking YES` logs every few seconds what the loaded add-ons do to the
    ///   web player's page: whether an ad blocker guards the player's answer, stops a request
    ///   to an ad server, and whether an ad is playing.
    /// - `-SpectoDownload <videoId>` downloads the video, as its Download button does, and logs
    ///   every few seconds how far it is; `-SpectoOpenDownloads YES` opens the Downloads list.
    ///   `-SpectoDownloadHeight 360` asks for that quality in place of 720p.
    ///   With `-SpectoCancelDownload <seconds>` the download is removed that long after it was
    ///   asked for, as Cancel Download does.
    /// - `-SpectoOffline YES` makes every request fail, as without a connection
    ///   (`DebugOfflineMode`): a simulator has no Airplane Mode.
    /// - `-SpectoRejectCookies YES` presses "Reject all" in YouTube's cookie question, which a
    ///   signed-out test profile in Europe gets before its first video plays. Only for a test
    ///   profile: in the app itself the viewer answers YouTube (`CookieChoice`).
    @MainActor
    enum MobileDebugLaunch {
        private static let rejectCookiesScript = """
        (function() {
            const dialog = document.querySelector('ytd-consent-bump-v2-lightbox');
            if (!dialog) { return 'no dialog'; }
            const button = Array.from(dialog.querySelectorAll('button')).find(b => /reject/i.test(b.textContent || b.ariaLabel || ''));
            if (!button) { return 'no button'; }
            button.click();
            return 'rejected';
        })();
        """

        private static let traceScript = """
        (function() {
            const v = document.querySelector('video.html5-main-video') || document.querySelector('video');
            const err = document.querySelector('.ytp-error-content-wrap, .ytp-error');
            return JSON.stringify({
                video: !!v, paused: v ? v.paused : null, time: v ? Math.round(v.currentTime) : null,
                ready: v ? v.readyState : null, net: v ? v.networkState : null,
                mediaError: v && v.error ? v.error.code : null, src: v ? (v.currentSrc || '').slice(0, 20) : null,
                size: v ? v.videoWidth + 'x' + v.videoHeight : null, rect: v ? Math.round(v.getBoundingClientRect().width) : null,
                visibility: document.visibilityState, consent: !!document.querySelector('ytd-consent-bump-v2-lightbox'),
                error: err ? (err.textContent || '').trim().slice(0, 80) : null,
                playerState: document.getElementById('movie_player')?.getPlayerState?.() ?? null
            });
        })();
        """

        /// `-SpectoTracePlayer YES`: every few seconds, what the web player's page and its view are doing.
        private static func tracePlayer(_ player: YouTubePlayerService) async {
            let controller = MobilePlaybackController.shared
            guard controller.engine == .web, let webView = YouTubeWatchWebView.shared.webView else {
                DiagnosticsLogger.player.info(
                    "Trace: own player; playing \(player.isPlaying) loading \(player.isPlaybackLoading), at \(Int(player.progress)) s"
                )
                return
            }
            let page = await (try? webView.evaluateJavaScript(self.traceScript)) as? String ?? "no answer"
            let inWindow = webView.window != nil
            let width = Int(webView.frame.width)
            let height = Int(webView.frame.height)
            DiagnosticsLogger.player.info(
                "Trace: web view in window \(inWindow), \(width)x\(height), hidden \(webView.isHidden); service playing \(player.isPlaying) loading \(player.isPlaybackLoading) at \(Int(player.progress)) s; page \(page, privacy: .public)"
            )
        }

        /// What an ad blocker changes in YouTube's page: whether the player's answer is guarded
        /// against ad fields and has none, whether a request to an ad server gets out while one
        /// to an ordinary server does, and whether an ad plays. `state` is the video's: paused,
        /// how much is loaded, and the page player's own state. Without a video, what the
        /// document came to: its state, its length and how many scripts it has.
        private static let adBlockingScript = """
        const descriptor = Object.getOwnPropertyDescriptor(window, 'ytInitialPlayerResponse');
        const reaches = async (url) => {
            try {
                await fetch(url, { mode: 'no-cors' });
                return true;
            } catch (error) {
                return false;
            }
        };
        const response = window.ytInitialPlayerResponse;
        const player = document.querySelector('.html5-video-player');
        const video = document.querySelector('video.html5-main-video') || document.querySelector('video');
        const status = response && response.playabilityStatus;
        return JSON.stringify({
            path: location.host + location.pathname,
            guarded: !!(descriptor && descriptor.get),
            adServerReached: await reaches('https://s.amazon-adsystem.com/x'),
            plainServerReached: await reaches('https://www.gstatic.com/generate_204'),
            adPlacements: !!(response && response.adPlacements),
            adSlots: !!(response && response.adSlots),
            playerAds: !!(response && response.playerAds),
            adShowing: !!(player && player.classList.contains('ad-showing')),
            time: video ? Math.round(video.currentTime) : null,
            state: video ? [video.paused, video.readyState, document.getElementById('movie_player')?.getPlayerState?.() ?? null] : null,
            playable: status ? status.status + (status.reason ? ': ' + status.reason : '') : null,
            document: video ? null : [document.readyState, document.documentElement.outerHTML.length, document.scripts.length]
        });
        """

        /// `-SpectoTraceAdBlocking YES`: every few seconds, what the loaded add-ons do to the web
        /// player's page.
        private static func traceAdBlocking() async {
            let manager = WebKitManager.shared
            for context in manager.webExtensionController.extensionContexts {
                let name = context.webExtension.displayName ?? "?"
                let errors = (context.errors + context.webExtension.errors).map(\.localizedDescription).joined(separator: " | ")
                DiagnosticsLogger.extensions.info(
                    "Trace: add-on \(name, privacy: .public): private data \(context.hasAccessToPrivateData), injected content \(context.hasInjectedContent), rules \(context.hasContentModificationRules), all sites \(context.hasAccessToAllURLs); errors: \(errors, privacy: .public)"
                )
            }
            guard MobilePlaybackController.shared.engine == .web, let webView = YouTubeWatchWebView.shared.webView else {
                DiagnosticsLogger.extensions.info("Trace: no web player on screen")
                return
            }
            let persistent = webView.configuration.websiteDataStore.isPersistent
            let answer = await (try? webView.callAsyncJavaScript(self.adBlockingScript, arguments: [:], in: nil, contentWorld: .page)) as? String
            DiagnosticsLogger.extensions.info(
                "Trace: page in a \(persistent ? "kept" : "cookie-free", privacy: .public) store: \(answer ?? "no answer", privacy: .public)"
            )
        }

        /// The hooks that keep running beside the video: the cookie answer, the quality and the
        /// two traces.
        private static func startHooks(_ defaults: UserDefaults, player: YouTubePlayerService) {
            if defaults.bool(forKey: "SpectoRejectCookies") {
                Task {
                    var didReject = false
                    for _ in 0 ..< 40 {
                        try? await Task.sleep(for: .seconds(3))
                        guard let webView = YouTubeWatchWebView.shared.webView else { continue }
                        if CookieChoice.shared.isWaiting {
                            let answer = try? await webView.evaluateJavaScript(self.rejectCookiesScript) as? String
                            DiagnosticsLogger.player.info("Test run: cookie question \(answer ?? "not answered")")
                            didReject = didReject || answer == "rejected"
                        } else if didReject {
                            // The dialog is gone and the answer is stored; the page plays after a reload.
                            player.reloadCurrentVideo()
                            player.resume()
                            return
                        }
                    }
                }
            }

            // `-SpectoQuality medium`: a simulator can't always decode the picture size YouTube's
            // page picks for a big screen, and then the video never starts.
            if let quality = defaults.string(forKey: "SpectoQuality"), !quality.isEmpty {
                Task {
                    for _ in 0 ..< 20 {
                        try? await Task.sleep(for: .seconds(3))
                        player.selectQuality(quality)
                        if player.isPlaying, player.progress > 1 {
                            return
                        }
                    }
                }
            }

            if defaults.bool(forKey: "SpectoTraceAdBlocking") {
                Task {
                    for _ in 0 ..< 40 {
                        try? await Task.sleep(for: .seconds(5))
                        await self.traceAdBlocking()
                    }
                }
            }

            if defaults.bool(forKey: "SpectoTracePlayer") {
                Task {
                    for _ in 0 ..< 40 {
                        try? await Task.sleep(for: .seconds(4))
                        await self.tracePlayer(player)
                    }
                }
            }
        }

        /// `-SpectoDownload` and `-SpectoOpenDownloads`: a download as the Download button
        /// starts it, followed in the log until it ends.
        private static func startDownloads(_ defaults: UserDefaults, router: AppRouter, auth: AuthService) {
            let videoId = defaults.string(forKey: "SpectoDownload") ?? ""
            let opensList = defaults.bool(forKey: "SpectoOpenDownloads")
            guard !videoId.isEmpty || opensList else { return }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(3))
                // Which store the page gets depends on whether anyone is signed in.
                for _ in 0 ..< 20 where auth.state == .initializing {
                    try? await Task.sleep(for: .milliseconds(500))
                }
                if opensList {
                    router.open(.downloads)
                }
                guard !videoId.isEmpty else { return }
                let downloads = VideoDownloads.shared
                let height = defaults.integer(forKey: "SpectoDownloadHeight")
                downloads.download(
                    YouTubeVideo(videoId: videoId, title: YouTubePlayerService.linkPlaceholderTitle),
                    height: height > 0 ? height : DownloadOption.standardHeight
                )
                let cancelsAfter = defaults.double(forKey: "SpectoCancelDownload")
                if cancelsAfter > 0 {
                    try? await Task.sleep(for: .seconds(cancelsAfter))
                    let percent = Int(downloads.progress * 100)
                    downloads.remove(videoId)
                    try? await Task.sleep(for: .seconds(3))
                    let isListed = downloads.video(videoId) != nil
                    DiagnosticsLogger.player.info(
                        "Test run: download cancelled at \(percent)%; listed \(isListed), downloading \(downloads.activeVideoId ?? "nothing")"
                    )
                    return
                }
                while let status = downloads.status(of: videoId), status == .waiting || status == .downloading {
                    DiagnosticsLogger.player.info("Test run: download \(status.rawValue), \(Int(downloads.progress * 100))%")
                    try? await Task.sleep(for: .seconds(3))
                }
                let video = downloads.video(videoId)
                let status = video?.status.rawValue ?? "gone"
                let reason = video?.failureReason ?? video?.failure?.rawValue ?? "-"
                let megabytes = (video?.byteCount ?? 0) / 1_000_000
                let title = video?.title ?? "-"
                DiagnosticsLogger.player.info(
                    "Test run: download ended as \(status), \(video?.height ?? 0)p, \(megabytes) MB, reason \(reason), title \(title)"
                )
            }
        }

        static func run(router: AppRouter, player: YouTubePlayerService, auth: AuthService) async {
            let defaults = UserDefaults.standard
            // The hooks watch whatever plays, also what a test run starts by hand (a song).
            self.startHooks(defaults, player: player)
            self.startDownloads(defaults, router: router, auth: auth)
            let songId = defaults.string(forKey: "SpectoOpenSong") ?? ""
            let videoId = defaults.string(forKey: "SpectoOpenVideo") ?? ""
            let opensShorts = defaults.bool(forKey: "SpectoOpenShorts")
            guard !songId.isEmpty || !videoId.isEmpty || opensShorts else { return }
            try? await Task.sleep(for: .seconds(2 + defaults.double(forKey: "SpectoOpenDelay")))
            // Which store the player's page gets depends on whether anyone is signed in.
            for _ in 0 ..< 20 where auth.state == .initializing {
                try? await Task.sleep(for: .milliseconds(500))
            }
            guard !opensShorts else {
                // As the Shorts row under You.
                router.open(.shorts)
                return
            }
            guard songId.isEmpty else {
                // As a tap on the song in one of YouTube Music's lists.
                let song = Song(id: songId, title: YouTubePlayerService.linkPlaceholderTitle, artists: [], videoId: songId)
                MusicPlayback.play([song], at: 0, player: player, auth: auth)
                return
            }
            router.open(video: YouTubeVideo(videoId: videoId, title: YouTubePlayerService.linkPlaceholderTitle))

            let delay = defaults.double(forKey: "SpectoPictureInPicture")
            guard delay > 0 else { return }
            while !player.isPlaying || player.progress < 1 {
                try? await Task.sleep(for: .milliseconds(500))
            }
            try? await Task.sleep(for: .seconds(delay))
            MobilePlaybackController.shared.togglePictureInPicture()
            try? await Task.sleep(for: .seconds(2))
            DiagnosticsLogger.player.info("Test run: Picture in Picture active: \(MobilePlaybackController.shared.isPictureInPictureActive)")
        }
    }
#endif
