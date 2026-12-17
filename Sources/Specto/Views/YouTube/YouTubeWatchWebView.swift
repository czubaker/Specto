// swiftlint:disable file_length
import os
import SwiftUI
import WebKit

// MARK: - YouTubeWatchWebView

/// Manages the single WebView used for regular YouTube video playback.
///
/// Parallel to `SingletonPlayerWebView` (music) but tuned to youtube.com
/// watch pages: its own observer script (`#movie_player` instead of
/// `ytmusic-*` selectors), its own message handler name (`youtubePlayer`),
/// and a chrome-hiding extraction that leaves only the video surface
/// visible so the page can dock into native Specto views.
///
/// Exactly one of music/video produces audio at a time — `PlaybackArbiter`
/// enforces the handoff.
@MainActor
final class YouTubeWatchWebView {
    static let shared = YouTubeWatchWebView()

    /// Creates an isolated wrapper for tests that exercise WebView lifecycle state.
    static func makeTestInstance(webView: WKWebView? = nil) -> YouTubeWatchWebView {
        let instance = YouTubeWatchWebView()
        instance.webView = webView
        return instance
    }

    private(set) var webView: WKWebView?
    weak var webKitManager: WebKitManager?
    private weak var currentContainer: PlatformView?
    #if os(macOS)
        /// The video on its way between the watch page and the player bar's slot.
        private var flight: YouTubeWatchSurfaceFlight?
    #endif
    private var usesCookieFreeDataStore: Bool?
    var currentVideoId: String?
    var coordinator: Coordinator?
    let logger = DiagnosticsLogger.player

    /// Seek position (seconds) to apply once the next page finishes loading.
    /// Used to resume a video at its prior position after a forced reload (e.g.
    /// an account/session-identity switch), since the `<video>` element does not
    /// exist until the new document loads. Cleared on apply.
    var pendingSeek: Double?

    /// Whether the next watch page starts silent: a paused video shown again
    /// after its page was freed (ADR-0074). YouTube starts it, and the
    /// service pauses it as soon as it does.
    var silencesNextDocument = false

    /// Whether the page and the installed document scripts are silent,
    /// until ``setVolume(_:)`` sets a level again.
    var installsSilentDocuments = false

    /// Monotonic counter for `load(videoId:)` calls. The pre-navigation pause is
    /// async, so a newer load can be requested before an older one's callback
    /// issues `webView.load`. The callback captures the generation and bails if
    /// superseded, so a stale reload can't navigate over a newer selection.
    private var loadGeneration = 0

    /// Tracks which full-page watch document may publish playback bridge events.
    private(set) var documentGeneration = WebPlaybackDocumentGeneration()
    var documentNavigations = WebPlaybackNavigationMap<WKNavigation, WebPlaybackTrackedNavigation>()
    private var cancelledDocumentNavigations = WebPlaybackNavigationMap<WKNavigation, WebPlaybackCancelledNavigation>()
    var continuationGenerationsAwaitingStart: Set<UInt64> = []
    var pendingSeeksByGeneration: [UInt64: Double] = [:]
    var pendingSeekVideoIdsByGeneration: [UInt64: String] = [:]
    var pendingSeekAttemptIDsByGeneration: [UInt64: UInt64] = [:]
    var nextPendingSeekAttemptID: UInt64 = 0
    var cancelledPendingSeekGenerations: Set<UInt64> = []
    var directSeekGenerations: Set<UInt64> = []
    var pendingSeekRetryCounts: [UInt64: Int] = [:]

    /// The Lighter Video Player's state for this session: the embed document,
    /// and the videos the embed player refused (ADR-0075).
    var embedSession = YouTubeEmbedSession()
    var embedWatchdog: Task<Void, Never>?

    private init() {}

    /// Get or create the watch WebView.
    func getWebView(
        webKitManager: WebKitManager,
        playerService: YouTubePlayerService,
        usesCookieFreeDataStore: Bool = false
    ) -> WKWebView {
        if let existing = webView, self.usesCookieFreeDataStore == usesCookieFreeDataStore {
            return existing
        }
        let previousContainer = self.currentContainer
        if self.webView != nil {
            self.logger.info("Recreating YouTube watch WebView for auth data-store boundary")
            self.tearDown()
        }

        self.logger.info("Creating YouTube watch WebView")
        self.usesCookieFreeDataStore = usesCookieFreeDataStore

        self.coordinator = Coordinator(playerService: playerService)

        let configuration = webKitManager.createWebViewConfiguration(
            websiteDataStore: usesCookieFreeDataStore
                ? PlaybackConsentCookie.makeCookieFreePlaybackDataStore()
                : nil
        )
        #if os(macOS)
            Self.allowSystemPictureInPicture(in: configuration)
        #endif
        configuration.userContentController.add(self.coordinator!, name: "youtubePlayer")
        self.installUserScripts(
            on: configuration.userContentController,
            targetVolume: playerService.volume,
            documentGeneration: Self.userScriptDocumentGeneration(from: self.documentGeneration)
        )

        let newWebView = ScrollForwardingWebView(frame: .zero, configuration: configuration)
        newWebView.navigationDelegate = self.coordinator
        // iPhone and iPad get the desktop page through WebKit's desktop mode instead
        // (`WebKitManager.applyDesktopClassBrowsing`), which a custom user agent would override.
        #if os(macOS)
            newWebView.customUserAgent = WebKitManager.userAgent
        #endif
        self.webKitManager = webKitManager
        webKitManager.registerExtensionHostWebView(newWebView, role: .youtubeWatch)

        // Kill the white flash between page navigations.
        newWebView.underPageBackgroundColor = .black

        #if DEBUG
            newWebView.isInspectable = true
        #endif

        self.webView = newWebView
        if let previousContainer {
            self.ensureInHierarchy(container: previousContainer)
        }
        return newWebView
    }

    /// Ensures the WebView fills the given container (reparenting if needed).
    func ensureInHierarchy(
        container: PlatformView,
        expectedVideoId: String? = nil,
        selectedVideoId: String? = nil
    ) {
        self.ensureInHierarchy(
            container: container,
            expectedVideoId: expectedVideoId,
            selectedVideoId: selectedVideoId,
            allowsMove: true
        )
    }

    /// `allowsMove` is false where a move lands: the video goes into its container at once.
    private func ensureInHierarchy(
        container: PlatformView,
        expectedVideoId: String?,
        selectedVideoId: String?,
        allowsMove: Bool
    ) {
        guard let webView else { return }
        #if os(macOS)
            // The video is on its way here already; it lands when the move ends.
            if let flight, flight.destination === container {
                return
            }
            // Another container asks for it mid-move: it goes there now, once the claim below
            // accepts it; a refused claim leaves the move as it is.
            let flightInProgress = self.flight
            let previousSize = webView.frame.size
            let isMoving = webView.superview !== container
            let departure = (webView.superview as? YouTubeWatchContainerView).flatMap(\.departure)
            // In the system's Picture in Picture window there's no video here to move.
            let isInPictureInPicture = self.coordinator?.playerService.isInSystemPictureInPicture == true
            if allowsMove, !isInPictureInPicture, isMoving, flightInProgress == nil, let departure,
               let destination = container as? YouTubeWatchContainerView,
               expectedVideoId == nil || expectedVideoId == selectedVideoId,
               let flight = YouTubeWatchSurfaceFlight.start(
                   surface: webView,
                   from: departure,
                   to: destination,
                   landed: { [weak self, weak destination] in
                       guard let self, let destination, self.flight?.destination === destination else { return }
                       let flight = self.flight
                       self.flight = nil
                       self.ensureInHierarchy(
                           container: destination,
                           expectedVideoId: nil,
                           selectedVideoId: nil,
                           allowsMove: false
                       )
                       flight?.finish()
                   }
               )
            {
                // Between the page and the player bar's slot, the video moves across
                // instead of appearing in the other place (ADR-0073).
                self.flight = flight
                self.currentContainer = container
                return
            }
        #endif
        guard YouTubeWatchSurfaceAttachment.claim(
            surface: webView,
            in: container,
            expectedVideoId: expectedVideoId,
            currentVideoId: selectedVideoId
        ) else { return }
        #if os(macOS)
            // The video has left the move's overlay for this container.
            if let flightInProgress {
                self.flight = nil
                flightInProgress.finish()
            }
        #endif
        self.currentContainer = container
        self.webKitManager?.extensionHostWebViewDidBecomeActive(webView)
        webView.fill(container)
        #if os(macOS)
            if isMoving,
               let container = container as? YouTubeWatchContainerView,
               YouTubeWatchContainerView.needsRedrawCover(from: previousSize, to: container.bounds.size)
            {
                container.coverUntilRedrawn(webView) { redrawn in
                    Self.waitForRedraw(of: webView, then: redrawn)
                }
            }
        #endif
    }

    #if os(macOS)
        /// Calls `redrawn` once the page has drawn a frame since now: the size
        /// change reaches the page before this script does, and two animation
        /// frames later it has been drawn at the new size.
        private static func waitForRedraw(of webView: WKWebView, then redrawn: @escaping @MainActor () -> Void) {
            webView.callAsyncJavaScript(
                "await new Promise(resolve => requestAnimationFrame(() => requestAnimationFrame(resolve)))",
                arguments: [:],
                in: nil,
                in: .defaultClient
            ) { _ in
                redrawn()
            }
        }
    #endif

    /// Loads a watch page for the given video, skipping if it is already current.
    func loadVideo(videoId: String) {
        guard videoId != self.currentVideoId else {
            self.logger.debug("YouTube video \(videoId) already loaded, skipping")
            return
        }
        // A normal (non-reload) load starts a fresh video: drop any pending
        // resume-seek left over from an interrupted identity-switch reload, so it
        // cannot be injected into a different video's document.
        self.pendingSeek = nil
        self.load(videoId: videoId)
    }

    /// Forces a full reload of the given video even when it is already current,
    /// optionally resuming at `resumeAt` seconds once the new page loads.
    ///
    /// Used after an account/session-identity switch: the page identity lives in
    /// the served document, so the in-flight watch page must be re-fetched under
    /// the new session for subsequent watch-history pings to attribute correctly.
    /// Also used when the embed player refuses a video, to load its watch page.
    func reloadVideo(videoId: String, resumeAt seconds: Double? = nil) {
        self.logger.info("Force-reloading YouTube video: \(videoId)")
        self.pendingSeek = seconds
        self.load(videoId: videoId)
    }

    @discardableResult
    func cancelPendingLoad() -> Bool {
        self.loadGeneration += 1
        var didCancelDocumentNavigation = false
        var cancelledResumeAt = self.pendingSeek
        var cancelledSelectedGeneration = false
        if let generation = self.documentGeneration.pendingGeneration {
            cancelledSelectedGeneration = true
            cancelledResumeAt = self.pendingSeeksByGeneration[generation] ?? cancelledResumeAt
            self.pendingSeeksByGeneration.removeValue(forKey: generation)
            self.pendingSeekVideoIdsByGeneration.removeValue(forKey: generation)
            self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: generation)
            self.pendingSeekRetryCounts.removeValue(forKey: generation)
            self.directSeekGenerations.remove(generation)
            self.documentGeneration.cancelPendingNavigation()
            didCancelDocumentNavigation = true
        }
        if let generation = self.documentGeneration.inFlightGeneration,
           self.documentGeneration.cancelInFlightNavigation(generation)
        {
            cancelledSelectedGeneration = true
            cancelledResumeAt = self.pendingSeeksByGeneration[generation] ?? cancelledResumeAt
            for (identifier, navigation) in self.documentNavigations
                where navigation.generation == generation
            {
                self.cancelledDocumentNavigations[identifier] = WebPlaybackCancelledNavigation(
                    generation: generation,
                    shouldReportFailure: true
                )
            }
            self.documentNavigations = self.documentNavigations.filter {
                $0.value.generation != generation
            }
            self.pendingSeeksByGeneration.removeValue(forKey: generation)
            self.pendingSeekVideoIdsByGeneration.removeValue(forKey: generation)
            self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: generation)
            self.pendingSeekRetryCounts.removeValue(forKey: generation)
            self.directSeekGenerations.remove(generation)
            didCancelDocumentNavigation = true
        }
        let committedLoadingGenerations = self.documentNavigations.values.compactMap { navigation in
            navigation.didCommit && navigation.generation == self.documentGeneration.currentGeneration
                ? navigation.generation
                : nil
        }
        if !committedLoadingGenerations.isEmpty {
            self.documentNavigations = self.documentNavigations.filter { _, navigation in
                !committedLoadingGenerations.contains(navigation.generation)
            }
            for generation in committedLoadingGenerations {
                if !cancelledSelectedGeneration {
                    cancelledResumeAt = self.pendingSeeksByGeneration[generation] ?? cancelledResumeAt
                }
                self.pendingSeeksByGeneration.removeValue(forKey: generation)
                self.pendingSeekVideoIdsByGeneration.removeValue(forKey: generation)
                self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: generation)
                self.pendingSeekRetryCounts.removeValue(forKey: generation)
                self.directSeekGenerations.remove(generation)
            }
            didCancelDocumentNavigation = true
        }
        if didCancelDocumentNavigation, let webView = self.webView {
            // PlayerService already owns the newly selected video. Re-authorizing
            // the outgoing document would split native/WebView identity, so keep
            // the selected video as a deferred reload for explicit resume.
            self.pauseSurvivingDocument(webView)
            self.currentVideoId = nil
            self.pendingSeek = nil
            self.documentGeneration.invalidate()
            self.coordinator?.playerService.handleWebNavigationCancellation(
                resumeAtOverride: cancelledResumeAt
            )
            self.refreshDocumentUserScripts(on: webView)
        }
        self.webView?.stopLoading()
        return didCancelDocumentNavigation
    }

    private func load(videoId: String) {
        guard let webView else {
            self.logger.error("YouTube watch load called but webView is nil")
            return
        }

        self.logger.info("Loading YouTube video: \(videoId) (was: \(self.currentVideoId ?? "none"))")
        self.cancelActiveDocumentNavigation(on: webView)
        self.currentVideoId = videoId

        self.loadGeneration += 1
        let navigationPendingSeek = self.pendingSeek
        let replacedGeneration = self.documentGeneration.currentGeneration
        if let replacedAttemptID = self.pendingSeekAttemptIDsByGeneration[replacedGeneration] {
            self.completePendingSeek(
                generation: replacedGeneration,
                attemptID: replacedAttemptID
            )
        }
        self.pendingSeek = navigationPendingSeek
        if let supersededGeneration = self.documentGeneration.pendingGeneration {
            self.pendingSeeksByGeneration.removeValue(forKey: supersededGeneration)
            self.pendingSeekVideoIdsByGeneration.removeValue(forKey: supersededGeneration)
            self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: supersededGeneration)
            self.pendingSeekRetryCounts.removeValue(forKey: supersededGeneration)
            self.directSeekGenerations.remove(supersededGeneration)
        }
        let navigationGeneration = self.documentGeneration.beginNavigation()
        if let navigationPendingSeek {
            self.pendingSeeksByGeneration[navigationGeneration] = navigationPendingSeek
            self.pendingSeekVideoIdsByGeneration[navigationGeneration] = videoId
            self.pendingSeekRetryCounts[navigationGeneration] = 0
            self.beginPendingSeekAttempt(generation: navigationGeneration)
        }
        self.installsSilentDocuments = self.silencesNextDocument
        self.silencesNextDocument = false
        let targetVolume = self.documentTargetVolume
        self.installUserScripts(
            on: webView.configuration.userContentController,
            targetVolume: targetVolume,
            documentGeneration: navigationGeneration,
            pendingSeek: navigationPendingSeek,
            pendingSeekVideoId: navigationPendingSeek == nil ? nil : videoId,
            pendingSeekAttemptID: self.pendingSeekAttemptIDsByGeneration[navigationGeneration]
        )

        guard let page = self.beginPlaybackPage(
            videoId: videoId,
            generation: navigationGeneration,
            start: navigationPendingSeek,
            lighterPlayerEnabled: SettingsManager.shared.youtubeLighterPlayerEnabled
        ) else {
            self.handlePendingDocumentNavigationFailure(webView: webView)
            return
        }
        // Do not wait for WebContent to acknowledge suppression. A provisional
        // process can defer the callback for seconds during rapid replacement;
        // document-generation gates reject stale bridge events and the immediate
        // navigation tears down outgoing media.
        webView.evaluateJavaScript(
            WebPlaybackDocumentGeneration.mediaSuppressionScript,
            completionHandler: nil
        )
        webView.evaluateJavaScript(
            "window.__spectoTargetVolume = \(targetVolume);",
            completionHandler: nil
        )
        self.startDocumentNavigation(
            on: webView,
            request: page.request,
            generation: navigationGeneration,
            pendingSeek: navigationPendingSeek,
            url: page.url,
            replacesInPlace: !page.isEmbed
        )
    }

    /// Stops playback and blanks the page (called when video playback is closed).
    func tearDown() {
        let blankURL = self.beginBlankDocumentNavigation()
        guard let webView else { return }
        self.logger.info("Tearing down YouTube watch WebView")
        self.loadGeneration += 1
        self.embedWatchdog?.cancel()
        self.embedWatchdog = nil
        self.currentVideoId = nil
        webView.evaluateJavaScript(
            "window.__spectoStopYTExtraction?.(); document.querySelector('video')?.pause()"
        ) { _, _ in }
        if let blankURL {
            webView.load(URLRequest(url: blankURL))
        }
        webView.configuration.userContentController.removeScriptMessageHandler(
            forName: "youtubePlayer"
        )
        webView.navigationDelegate = nil
        webView.removeFromSuperview()
        self.webKitManager?.unregisterExtensionHostWebView(role: .youtubeWatch)
        self.webView = nil
        self.coordinator = nil
        self.currentContainer = nil
        self.usesCookieFreeDataStore = nil
        self.silencesNextDocument = false
        self.installsSilentDocuments = false
    }
}

extension YouTubeWatchWebView {
    // MARK: - User Scripts

    private func beginBlankDocumentNavigation() -> URL? {
        self.documentNavigations.removeAll()
        self.cancelledDocumentNavigations.removeAll()
        self.continuationGenerationsAwaitingStart.removeAll()
        self.pendingSeeksByGeneration.removeAll()
        self.pendingSeekVideoIdsByGeneration.removeAll()
        self.pendingSeekAttemptIDsByGeneration.removeAll()
        self.cancelledPendingSeekGenerations.removeAll()
        self.directSeekGenerations.removeAll()
        self.pendingSeekRetryCounts.removeAll()
        let generation = self.documentGeneration.beginBlankNavigation()
        return WebPlaybackDocumentGeneration.blankURL(generation: generation)
    }

    func recordAcceptedMainFrameResponse(_ response: URLResponse) {
        guard let currentVideoId = self.currentVideoId else { return }
        _ = self.documentGeneration.recordSuccessfulPlaybackResponse(
            url: response.url,
            host: "www.youtube.com",
            videoID: currentVideoId
        )
    }

    private func startDocumentNavigation(
        on webView: WKWebView,
        request: URLRequest,
        generation: UInt64,
        pendingSeek: Double?,
        url: URL,
        replacesInPlace: Bool = true
    ) {
        guard webView === self.webView else {
            if self.documentGeneration.pendingGeneration == generation {
                self.handlePendingDocumentNavigationFailure(webView: webView)
            }
            return
        }
        guard self.documentGeneration.startNavigation(generation) else {
            self.logger.debug("YouTube load superseded before navigation; skipping stale \(url.absoluteString)")
            return
        }
        // An embed loads through `load(_:)`, never in place: the outgoing
        // page's `location.replace` would send its own URL as the Referer,
        // which the embed player refuses (ADR-0075).
        if replacesInPlace,
           WebPlaybackDocumentGeneration.isExpectedPlaybackURL(
               webView.url,
               host: "www.youtube.com"
           )
        {
            webView.evaluateJavaScript(
                WebPlaybackDocumentGeneration.locationReplacementScript(for: url)
            ) { [weak self, weak webView] _, error in
                guard let self,
                      let webView,
                      webView === self.webView,
                      self.documentGeneration.inFlightGeneration == generation,
                      self.documentGeneration.pendingGeneration == nil
                else { return }
                guard error == nil
                    || WebPlaybackDocumentGeneration.generation(from: webView.url) == generation
                else {
                    self.handleCurrentDocumentNavigationFailure(
                        generation,
                        webView: webView,
                        resumeAtOverride: pendingSeek
                    )
                    return
                }
            }
            return
        }
        guard let navigation = webView.load(request) else {
            self.handleCurrentDocumentNavigationFailure(generation, webView: webView)
            return
        }
        self.documentNavigations[navigation] = WebPlaybackTrackedNavigation(
            generation: generation,
            pendingSeek: self.pendingSeeksByGeneration[generation] ?? pendingSeek
        )
    }

    func startBoundNavigationContinuation(
        on webView: WKWebView,
        request: URLRequest,
        generation: UInt64
    ) {
        guard webView === self.webView,
              self.documentGeneration.inFlightGeneration == generation,
              self.documentGeneration.pendingGeneration == nil
        else {
            self.continuationGenerationsAwaitingStart.remove(generation)
            return
        }
        guard let navigation = webView.load(request) else {
            self.continuationGenerationsAwaitingStart.remove(generation)
            self.handleCurrentDocumentNavigationFailure(generation, webView: webView)
            return
        }
        self.documentNavigations[navigation] = WebPlaybackTrackedNavigation(
            generation: generation,
            pendingSeek: self.pendingSeeksByGeneration[generation]
        )
        self.continuationGenerationsAwaitingStart.remove(generation)
    }

    private func cancelActiveDocumentNavigation(on webView: WKWebView) {
        guard let generation = self.documentGeneration.inFlightGeneration else { return }
        for (identifier, navigation) in self.documentNavigations
            where navigation.generation == generation
        {
            self.cancelledDocumentNavigations[identifier] = WebPlaybackCancelledNavigation(
                generation: generation,
                shouldReportFailure: false
            )
        }
        self.documentNavigations = self.documentNavigations.filter {
            $0.value.generation != generation
        }
        self.pendingSeeksByGeneration.removeValue(forKey: generation)
        self.pendingSeekVideoIdsByGeneration.removeValue(forKey: generation)
        self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: generation)
        self.directSeekGenerations.remove(generation)
        self.pendingSeekRetryCounts.removeValue(forKey: generation)
        _ = self.documentGeneration.cancelInFlightNavigation(generation)
        self.continuationGenerationsAwaitingStart.remove(generation)
        webView.stopLoading()
    }

    func trackDocumentNavigationStart(_ navigation: WKNavigation?, webView: WKWebView) {
        guard webView === self.webView,
              let navigation,
              self.documentNavigations[navigation] == nil,
              let generation = WebPlaybackDocumentGeneration.generation(from: webView.url)
              ?? (self.documentGeneration.committedIntermediaryGeneration
                  == self.documentGeneration.inFlightGeneration
                  && WebPlaybackDocumentGeneration.isAllowedPlaybackNavigationURL(
                      webView.url,
                      playbackHost: "www.youtube.com"
                  ) ? self.documentGeneration.inFlightGeneration : nil),
              generation == self.documentGeneration.inFlightGeneration
        else { return }
        self.documentNavigations[navigation] = WebPlaybackTrackedNavigation(
            generation: generation,
            pendingSeek: self.pendingSeeksByGeneration[generation]
        )
    }

    func handleDocumentNavigationRedirect(_ navigation: WKNavigation?, webView: WKWebView) {
        guard webView === self.webView,
              let navigation,
              let trackedNavigation = self.documentNavigations[navigation],
              trackedNavigation.generation == self.documentGeneration.inFlightGeneration,
              self.documentGeneration.pendingGeneration == nil
        else { return }
        let targetVolume = self.documentTargetVolume
        self.installUserScripts(
            on: webView.configuration.userContentController,
            targetVolume: targetVolume,
            documentGeneration: trackedNavigation.generation,
            pendingSeek: trackedNavigation.pendingSeek,
            pendingSeekVideoId: self.pendingSeekVideoIdsByGeneration[trackedNavigation.generation],
            pendingSeekAttemptID: self.pendingSeekAttemptIDsByGeneration[trackedNavigation.generation]
        )
    }

    func commitDocumentNavigation(_ navigation: WKNavigation?, webView: WKWebView) {
        guard webView === self.webView else { return }
        if let navigation,
           let cancelledNavigation = self.cancelledDocumentNavigations[navigation]
        {
            if WebPlaybackDocumentGeneration.shouldSuppressCancelledNavigationCommit(
                cancelledGeneration: cancelledNavigation.generation,
                committedURL: webView.url,
                pendingGeneration: self.documentGeneration.pendingGeneration,
                inFlightGeneration: self.documentGeneration.inFlightGeneration,
                currentGeneration: self.documentGeneration.currentGeneration
            ) {
                let replacementGeneration = self.documentGeneration.pendingGeneration
                    ?? self.documentGeneration.inFlightGeneration
                if let replacementGeneration,
                   replacementGeneration != cancelledNavigation.generation
                {
                    self.suppressSurvivingDocumentMedia(webView)
                } else {
                    self.pauseSurvivingDocument(webView)
                }
            }
            return
        }
        if WebPlaybackDocumentGeneration.isInternalBlankNavigation(webView.url) {
            guard self.documentGeneration.ownsBlankNavigation(webView.url) else {
                self.handleUnexpectedBlankDocumentCommit(navigation, webView: webView)
                return
            }
            return
        }
        guard let navigation,
              var trackedNavigation = self.documentNavigations[navigation]
        else { return }
        trackedNavigation.didCommit = true
        if let currentVideoId = self.currentVideoId,
           WebPlaybackDocumentGeneration.isExpectedPlaybackURL(
               webView.url,
               host: "www.youtube.com",
               videoID: currentVideoId
           )
        {
            guard self.documentGeneration.commitNavigation(
                trackedNavigation.generation,
                expectedVideoID: currentVideoId
            ) else { return }
            trackedNavigation.didActivatePlaybackOrigin = true
        } else if WebPlaybackDocumentGeneration.isTrustedIntermediaryURL(webView.url) {
            guard self.documentGeneration.commitIntermediaryNavigation(
                trackedNavigation.generation
            ) else { return }
        }
        self.documentNavigations[navigation] = trackedNavigation
        if trackedNavigation.didActivatePlaybackOrigin {
            if self.cancelledPendingSeekGenerations.remove(trackedNavigation.generation) != nil {
                webView.evaluateJavaScript(
                    Self.pendingSeekCancellationScript(
                        documentGeneration: trackedNavigation.generation
                    ),
                    completionHandler: nil
                )
            } else {
                self.injectPendingSeekIfNeeded(
                    generation: trackedNavigation.generation,
                    webView: webView
                )
            }
        }
    }

    func consumeCancelledDocumentNavigation(
        _ navigation: WKNavigation?
    ) -> WebPlaybackCancelledNavigation? {
        guard let navigation else { return nil }
        return self.cancelledDocumentNavigations.removeValue(
            forKey: navigation
        )
    }

    func finishDocumentNavigation(_ navigation: WKNavigation?, webView: WKWebView) -> Bool {
        guard webView === self.webView else { return false }
        if WebPlaybackDocumentGeneration.isInternalBlankNavigation(webView.url) {
            guard self.documentGeneration.ownsBlankNavigation(webView.url) else {
                self.handleUnexpectedBlankDocumentCommit(navigation, webView: webView)
                return false
            }
            return true
        }
        guard let navigation,
              let trackedNavigation = self.documentNavigations.removeValue(
                  forKey: navigation
              )
        else { return false }
        guard trackedNavigation.didCommit else {
            self.handleCurrentDocumentNavigationFailure(
                trackedNavigation.generation,
                webView: webView
            )
            return false
        }
        if !trackedNavigation.didActivatePlaybackOrigin {
            return WebPlaybackDocumentGeneration.isAllowedPlaybackNavigationURL(
                webView.url,
                playbackHost: "www.youtube.com"
            ) && trackedNavigation.generation == self.documentGeneration.inFlightGeneration
        }
        guard self.documentGeneration.canFinishNavigation(
            trackedNavigation.generation
        ) else { return false }
        if trackedNavigation.pendingSeek == nil {
            self.pendingSeeksByGeneration.removeValue(forKey: trackedNavigation.generation)
            self.pendingSeekVideoIdsByGeneration.removeValue(forKey: trackedNavigation.generation)
            self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: trackedNavigation.generation)
            self.pendingSeekRetryCounts.removeValue(forKey: trackedNavigation.generation)
            self.directSeekGenerations.remove(trackedNavigation.generation)
        }
        return true
    }

    private func handleUnexpectedBlankDocumentCommit(
        _ navigation: WKNavigation?,
        webView: WKWebView
    ) {
        guard webView === self.webView else { return }
        if let navigation,
           self.documentNavigations[navigation] != nil
        {
            self.failDocumentNavigation(navigation, webView: webView)
            return
        }
        if let generation = self.documentGeneration.inFlightGeneration {
            let resumeAt = self.pendingSeeksByGeneration[generation]
            self.documentNavigations = self.documentNavigations.filter {
                $0.value.generation != generation
            }
            self.continuationGenerationsAwaitingStart.remove(generation)
            self.handleCurrentDocumentNavigationFailure(
                generation,
                webView: webView,
                resumeAtOverride: resumeAt
            )
        } else if self.documentGeneration.pendingGeneration != nil {
            self.handlePendingDocumentNavigationFailure(webView: webView)
        } else if self.currentVideoId != nil {
            self.handleCommittedDocumentNavigationFailure(
                self.documentGeneration.currentGeneration,
                webView: webView,
                resumeAtOverride: self.pendingSeek
            )
        }
    }

    private func failDocumentNavigation(_ navigation: WKNavigation?, webView: WKWebView) {
        if let navigation {
            self.cancelledDocumentNavigations.removeValue(forKey: navigation)
        }
        guard webView === self.webView,
              let navigation,
              let trackedNavigation = self.documentNavigations.removeValue(
                  forKey: navigation
              )
        else { return }
        let resumeAt = trackedNavigation.pendingSeek
        self.pendingSeeksByGeneration.removeValue(forKey: trackedNavigation.generation)
        self.pendingSeekVideoIdsByGeneration.removeValue(forKey: trackedNavigation.generation)
        self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: trackedNavigation.generation)
        self.pendingSeekRetryCounts.removeValue(forKey: trackedNavigation.generation)
        self.directSeekGenerations.remove(trackedNavigation.generation)
        if trackedNavigation.didActivatePlaybackOrigin {
            self.handleCommittedDocumentNavigationFailure(
                trackedNavigation.generation,
                webView: webView,
                resumeAtOverride: resumeAt
            )
        } else {
            self.handleCurrentDocumentNavigationFailure(
                trackedNavigation.generation,
                webView: webView,
                resumeAtOverride: resumeAt
            )
        }
    }

    private func handleCurrentDocumentNavigationFailure(
        _ generation: UInt64,
        webView: WKWebView,
        resumeAtOverride: Double? = nil
    ) {
        guard self.documentGeneration.cancelInFlightNavigation(generation) else { return }
        self.pendingSeeksByGeneration.removeValue(forKey: generation)
        self.pendingSeekVideoIdsByGeneration.removeValue(forKey: generation)
        self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: generation)
        self.pendingSeekRetryCounts.removeValue(forKey: generation)
        self.directSeekGenerations.remove(generation)
        self.pauseSurvivingDocument(webView)
        self.currentVideoId = nil
        self.documentGeneration.invalidate()
        self.coordinator?.playerService.handleWebNavigationFailure(
            resumeAtOverride: resumeAtOverride
        )
        self.refreshDocumentUserScripts(on: webView)
    }

    private func handlePendingDocumentNavigationFailure(webView: WKWebView) {
        let resumeAt = self.pendingSeek
            ?? self.documentGeneration.pendingGeneration.flatMap { self.pendingSeeksByGeneration[$0] }
        self.documentGeneration.cancelPendingNavigation()
        self.pendingSeeksByGeneration.removeAll()
        self.pendingSeekVideoIdsByGeneration.removeAll()
        self.pendingSeekAttemptIDsByGeneration.removeAll()
        self.cancelledPendingSeekGenerations.removeAll()
        self.directSeekGenerations.removeAll()
        self.pauseSurvivingDocument(webView)
        self.currentVideoId = nil
        self.documentGeneration.invalidate()
        self.coordinator?.playerService.handleWebNavigationFailure(resumeAtOverride: resumeAt)
        self.refreshDocumentUserScripts(on: webView)
    }

    private func handleCommittedDocumentNavigationFailure(
        _ generation: UInt64,
        webView: WKWebView,
        resumeAtOverride: Double? = nil
    ) {
        guard self.documentGeneration.currentGeneration == generation,
              self.documentGeneration.pendingGeneration == nil,
              self.documentGeneration.inFlightGeneration == nil
        else { return }
        self.pauseSurvivingDocument(webView)
        self.currentVideoId = nil
        self.documentGeneration.invalidate()
        self.coordinator?.playerService.handleWebNavigationFailure(
            resumeAtOverride: resumeAtOverride
        )
        self.refreshDocumentUserScripts(on: webView)
    }

    func handleDocumentNavigationFailure(
        _ navigation: WKNavigation?,
        webView: WKWebView,
        error: Error
    ) {
        if WebPlaybackNavigationFailure.isRetryableCancellation(error) {
            guard let navigation,
                  let trackedNavigation = self.documentNavigations[navigation]
            else {
                if let navigation,
                   let cancelledNavigation = self.cancelledDocumentNavigations.removeValue(
                       forKey: navigation
                   )
                {
                    if cancelledNavigation.shouldReportFailure {
                        self.webKitManager?.extensionHostWebViewDidFailNavigation(webView)
                    }
                    return
                }
                self.webKitManager?.extensionHostWebViewDidFailNavigation(webView)
                return
            }
            let hasSameGenerationSuccessor = self.documentNavigations.contains { key, candidate in
                key !== navigation
                    && candidate.generation == trackedNavigation.generation
            }
            if !trackedNavigation.didActivatePlaybackOrigin,
               hasSameGenerationSuccessor
               || self.continuationGenerationsAwaitingStart.contains(trackedNavigation.generation)
            {
                self.documentNavigations.removeValue(forKey: navigation)
                self.webKitManager?.extensionHostWebViewDidFailNavigation(webView)
                return
            }
        }
        self.failDocumentNavigation(navigation, webView: webView)
        self.webKitManager?.extensionHostWebViewDidFailNavigation(webView)
    }

    private func pauseSurvivingDocument(_ webView: WKWebView) {
        webView.stopLoading()
        self.suppressSurvivingDocumentMedia(webView)
    }

    private func suppressSurvivingDocumentMedia(_ webView: WKWebView) {
        webView.evaluateJavaScript(
            WebPlaybackDocumentGeneration.mediaSuppressionScript,
            completionHandler: nil
        )
    }

    func beginContentProcessRecovery(webView: WKWebView) -> Bool {
        guard webView === self.webView else { return false }
        self.documentNavigations.removeAll()
        self.cancelledDocumentNavigations.removeAll()
        self.documentGeneration.invalidate()
        self.pendingSeeksByGeneration.removeAll()
        self.pendingSeekVideoIdsByGeneration.removeAll()
        self.pendingSeekAttemptIDsByGeneration.removeAll()
        self.directSeekGenerations.removeAll()
        self.pendingSeekRetryCounts.removeAll()
        self.currentVideoId = nil
        return true
    }

    func installUserScripts(
        on contentController: WKUserContentController,
        targetVolume: Double,
        documentGeneration: UInt64,
        pendingSeek: Double? = nil,
        pendingSeekVideoId: String? = nil,
        pendingSeekAttemptID: UInt64? = nil
    ) {
        contentController.removeAllUserScripts()

        let bootstrap = WKUserScript(
            source: Self.pageBootstrapScript(
                targetVolume: targetVolume,
                documentGeneration: documentGeneration,
                pendingSeek: pendingSeek,
                pendingSeekVideoId: pendingSeekVideoId,
                pendingSeekAttemptID: pendingSeekAttemptID
            ),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(bootstrap)

        // Black from first paint — no YouTube layout flash before extraction.
        let blackout = WKUserScript(
            source: Self.blackoutScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(blackout)

        let fullscreenRedirect = WKUserScript(
            source: Self.fullscreenRedirectScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(fullscreenRedirect)

        #if os(macOS)
            contentController.addUserScript(WKUserScript(
                source: Self.pictureInPictureObserverScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        #endif

        #if os(iOS)
            // An iPhone plays a video inside the page only when its element says `playsinline`.
            contentController.addUserScript(WKUserScript(
                source: Self.inlinePlaybackScript,
                injectionTime: .atDocumentStart,
                forMainFrameOnly: true
            ))
        #endif

        let observer = WKUserScript(
            source: Self.observerScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        contentController.addUserScript(observer)

        let extraction = WKUserScript(
            source: Self.extractionScript,
            injectionTime: .atDocumentEnd,
            forMainFrameOnly: true
        )
        contentController.addUserScript(extraction)

        // Reports a refusal on an embed page; a no-op on the watch page.
        let embedRefusal = WKUserScript(
            source: YouTubeEmbedPlayer.refusalScript,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        )
        contentController.addUserScript(embedRefusal)
    }
}
