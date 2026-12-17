import WebKit

// MARK: - YouTubeWatchWebView.Coordinator

extension YouTubeWatchWebView {
    // MARK: - Coordinator

    final class Coordinator: NSObject, WKNavigationDelegate, WKScriptMessageHandler {
        let playerService: YouTubePlayerService

        init(playerService: YouTubePlayerService) {
            self.playerService = playerService
        }

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            let watchWebView = YouTubeWatchWebView.shared
            if let body = message.body as? [String: Any],
               let refusal = YouTubeEmbedRefusal(body: body)
            {
                if YouTubeWatchWebView.acceptsBridgeSource(
                    isMainFrame: message.frameInfo.isMainFrame,
                    sourceScheme: message.frameInfo.securityOrigin.protocol,
                    sourceHost: message.frameInfo.securityOrigin.host
                ),
                    let generation = YouTubeWatchWebView.embedRefusalGeneration(
                        rawDocumentGeneration: body["documentGeneration"],
                        sourceWebView: message.webView,
                        currentWebView: watchWebView.webView,
                        documentGeneration: watchWebView.documentGeneration
                    )
                {
                    watchWebView.fallBackToWatchPage(fromEmbed: generation, refusal: refusal)
                }
                return
            }
            #if os(macOS)
                if let body = message.body as? [String: Any],
                   body["type"] as? String == YouTubeWatchWebView.pictureInPictureMessageType
                {
                    self.handlePictureInPicture(body, message: message, watchWebView: watchWebView)
                    return
                }
            #endif
            guard let body = message.body as? [String: Any],
                  let messageDocumentGeneration = WebPlaybackDocumentGeneration.decode(
                      body["documentGeneration"]
                  ),
                  YouTubeWatchWebView.acceptsBridgeSource(
                      isMainFrame: message.frameInfo.isMainFrame,
                      sourceScheme: message.frameInfo.securityOrigin.protocol,
                      sourceHost: message.frameInfo.securityOrigin.host
                  ),
                  YouTubeWatchWebView.acceptsBridgeMessage(
                      sourceWebView: message.webView,
                      currentWebView: watchWebView.webView,
                      documentGeneration: watchWebView.documentGeneration,
                      rawDocumentGeneration: messageDocumentGeneration
                  ),
                  let type = body["type"] as? String
            else { return }

            switch type {
            case "STATE_UPDATE":
                if body["hasReadyMedia"] as? Bool == true {
                    watchWebView.noteEmbedReadyMedia(generation: messageDocumentGeneration)
                }
                self.handleStateUpdate(body, documentGeneration: messageDocumentGeneration)
            case "VIDEO_ENDED":
                self.handleVideoEnded(body, documentGeneration: messageDocumentGeneration)
            case "TOGGLE_FULLSCREEN":
                self.playerService.openFullView()
            default:
                return
            }
        }

        #if os(macOS)
            /// The page's video went into the system's Picture in Picture
            /// window, or came back (ADR-0085). Coming back is taken from any
            /// document of this web view, since the old page can be on its
            /// way out; going in only from the current one.
            private func handlePictureInPicture(
                _ body: [String: Any],
                message: WKScriptMessage,
                watchWebView: YouTubeWatchWebView
            ) {
                guard message.frameInfo.isMainFrame,
                      message.webView === watchWebView.webView,
                      let isActive = body["isActive"] as? Bool
                else { return }
                if isActive {
                    guard let generation = WebPlaybackDocumentGeneration.decode(body["documentGeneration"]),
                          watchWebView.documentGeneration.accepts(generation: generation)
                    else { return }
                }
                self.playerService.systemPictureInPictureDidChange(isActive: isActive)
            }
        #endif

        private func handleStateUpdate(
            _ body: [String: Any],
            documentGeneration: UInt64
        ) {
            let update = YouTubePlayerService.PlaybackUpdate(
                isPlaying: body["isPlaying"] as? Bool ?? false,
                progress: body["progress"] as? Double ?? 0,
                duration: body["duration"] as? Double ?? 0,
                hasReadyMedia: body["hasReadyMedia"] as? Bool ?? false,
                hasMediaError: body["hasMediaError"] as? Bool ?? false,
                videoId: (body["videoId"] as? String).flatMap { $0.isEmpty ? nil : $0 },
                boundVideoId: (body["boundVideoId"] as? String)
                    .flatMap { $0.isEmpty ? nil : $0 },
                title: body["title"] as? String,
                isAd: body["isAd"] as? Bool ?? false,
                isLive: body["isLive"] as? Bool ?? false,
                isLiveDvr: body["isLiveDvr"] as? Bool ?? false,
                didApplyPendingSeek: body["pendingSeekApplied"] as? Bool ?? false,
                didFailPendingSeek: body["pendingSeekFailed"] as? Bool ?? false,
                pendingSeekTarget: body["pendingSeekTarget"] as? Double,
                pendingSeekVideoId: (body["pendingSeekVideoId"] as? String)
                    .flatMap { $0.isEmpty ? nil : $0 },
                pendingSeekAttempt: WebPlaybackDocumentGeneration.decode(
                    body["pendingSeekAttempt"]
                ),
                nativePausePending: body["nativePausePending"] as? Bool ?? false,
                captionTrack: body["captionTrack"] as? String,
                userPlayInputAtMilliseconds: body["userPlayInputAtMilliseconds"] as? Double,
                eventIssuedAtMilliseconds: body["eventIssuedAtMilliseconds"] as? Double,
                playbackOccurrence: Self.playbackOccurrence(
                    from: body,
                    documentGeneration: documentGeneration
                )
            )
            // WebKit has already admitted this main-frame message for the active
            // document. Persist the recovery-only marker synchronously so a
            // process-termination callback cannot invalidate the generation first.
            self.playerService.recordPostConclusionAutoplayTransitionIfNeeded(update)
            Task { @MainActor in
                guard YouTubeWatchWebView.shared.documentGeneration.accepts(
                    generation: documentGeneration
                ) else { return }
                guard self.playerService.acceptsPlaybackOccurrence(
                    update.playbackOccurrence
                ) else { return }
                var validatedUpdate = update
                if update.didApplyPendingSeek,
                   let target = update.pendingSeekTarget,
                   let pendingSeekVideoId = update.pendingSeekVideoId,
                   let pendingSeekAttempt = update.pendingSeekAttempt
                {
                    let didAcceptSeek = YouTubeWatchWebView.shared.completePendingSeek(
                        generation: documentGeneration,
                        attemptID: pendingSeekAttempt,
                        target: target,
                        videoId: pendingSeekVideoId
                    )
                    if !didAcceptSeek {
                        validatedUpdate.didApplyPendingSeek = false
                    }
                }
                self.playerService.updatePlaybackState(validatedUpdate)
                self.reconcilePendingSeek(
                    after: validatedUpdate,
                    documentGeneration: documentGeneration
                )
            }
        }

        @MainActor
        private func reconcilePendingSeek(
            after update: YouTubePlayerService.PlaybackUpdate,
            documentGeneration: UInt64
        ) {
            if !update.isAd, update.hasReadyMedia {
                YouTubeWatchWebView.shared.discardPendingSeekIfActiveVideoChanged(
                    generation: documentGeneration
                )
            }
            guard let target = update.pendingSeekTarget,
                  let pendingSeekVideoId = update.pendingSeekVideoId,
                  let pendingSeekAttempt = update.pendingSeekAttempt
            else { return }

            if update.didFailPendingSeek {
                let didExhaustRetries = YouTubeWatchWebView.shared.retryPendingSeek(
                    generation: documentGeneration,
                    target: target,
                    videoId: pendingSeekVideoId,
                    attemptID: pendingSeekAttempt
                )
                if didExhaustRetries {
                    self.playerService.handlePendingSeekExhausted(
                        videoId: pendingSeekVideoId,
                        target: target
                    )
                }
            }
        }

        private func handleVideoEnded(
            _ body: [String: Any],
            documentGeneration: UInt64
        ) {
            let videoId = (body["videoId"] as? String).flatMap { $0.isEmpty ? nil : $0 }
            let endedDuringAd = body["isAd"] as? Bool ?? false
            let playbackOccurrence = Self.playbackOccurrence(
                from: body,
                documentGeneration: documentGeneration
            )
            let endedSeekAttempt = WebPlaybackDocumentGeneration.decode(
                body["pendingSeekAttempt"]
            )
            let eventIssuedAtMilliseconds = body["eventIssuedAtMilliseconds"] as? Double
            guard !endedDuringAd else { return }
            // The outer bridge admission already validated WebView identity and
            // document generation. Commit this terminal occurrence synchronously;
            // a process-termination callback may invalidate the document next.
            let didAcceptEnd = self.playerService.handleVideoEnded(
                videoId: videoId,
                playbackOccurrence: playbackOccurrence,
                eventIssuedAtMilliseconds: eventIssuedAtMilliseconds
            )
            if didAcceptEnd, let endedSeekAttempt {
                YouTubeWatchWebView.shared.completePendingSeek(
                    generation: documentGeneration,
                    attemptID: endedSeekAttempt
                )
            }
        }

        private static func playbackOccurrence(
            from body: [String: Any],
            documentGeneration: UInt64
        ) -> YouTubePlaybackOccurrence? {
            guard let mediaGeneration = WebPlaybackDocumentGeneration.decode(
                body["mediaGeneration"]
            ), mediaGeneration > 0 else { return nil }
            return YouTubePlaybackOccurrence(
                documentGeneration: documentGeneration,
                mediaGeneration: mediaGeneration
            )
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
        ) {
            YouTubeWatchWebView.shared.decideNavigationPolicy(
                webView: webView,
                navigationAction: navigationAction,
                decisionHandler: decisionHandler
            )
        }

        func webView(
            _: WKWebView,
            decidePolicyFor navigationResponse: WKNavigationResponse,
            decisionHandler: @escaping @MainActor (WKNavigationResponsePolicy) -> Void
        ) {
            guard navigationResponse.isForMainFrame else {
                decisionHandler(.allow)
                return
            }
            let watchWebView = YouTubeWatchWebView.shared
            let isAllowed = YouTubeWatchWebView.acceptsMainFrameResponse(
                navigationResponse.response,
                expectedVideoID: watchWebView.currentVideoId
                    ?? self.playerService.currentVideo?.videoId,
                documentGeneration: watchWebView.documentGeneration
            )
            if isAllowed {
                watchWebView.recordAcceptedMainFrameResponse(navigationResponse.response)
            }
            decisionHandler(isAllowed ? .allow : .cancel)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            YouTubeWatchWebView.shared.trackDocumentNavigationStart(navigation, webView: webView)
            YouTubeWatchWebView.shared.webKitManager?.extensionHostWebViewDidStartNavigation(webView)
        }

        func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
            YouTubeWatchWebView.shared.handleDocumentNavigationRedirect(navigation, webView: webView)
        }

        func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
            YouTubeWatchWebView.shared.commitDocumentNavigation(navigation, webView: webView)
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            if let cancelledNavigation = YouTubeWatchWebView.shared.consumeCancelledDocumentNavigation(
                navigation
            ) {
                if cancelledNavigation.shouldReportFailure {
                    YouTubeWatchWebView.shared.webKitManager?.extensionHostWebViewDidFailNavigation(webView)
                }
                return
            }
            guard YouTubeWatchWebView.shared.finishDocumentNavigation(
                navigation,
                webView: webView
            ) else {
                YouTubeWatchWebView.shared.webKitManager?.extensionHostWebViewDidFailNavigation(webView)
                return
            }
            YouTubeWatchWebView.shared.webKitManager?.extensionHostWebViewDidFinishNavigation(webView)

            // A trusted interstitial (consent, sign-in) is allowed to commit
            // here so the user can read and act on it, but the document-start
            // blackout leaves it invisible and un-hit-testable. Reveal it, then
            // fall through — it is not a playback URL, so the guard below returns.
            //
            // Trusted same-generation form POSTs are admitted unchanged by the
            // navigation policy so their bodies survive; subsequent GET
            // continuations are rebound with the generation token as before.
            if WebPlaybackDocumentGeneration.isTrustedIntermediaryURL(webView.url) {
                webView.evaluateJavaScript(
                    YouTubeWatchWebView.revealInterstitialScript,
                    completionHandler: nil
                )
            }

            guard WebPlaybackDocumentGeneration.isExpectedPlaybackURL(
                webView.url,
                host: "www.youtube.com"
            ) else { return }
            DiagnosticsLogger.player.info(
                "YouTube watch WebView finished loading: \(webView.url?.absoluteString ?? "nil")"
            )

            // The resume-seek for an identity-switch reload is applied by the
            // observer's applyPendingSeek (gated on the <video> existing and being
            // seekable), not here: at didFinish the element often does not exist
            // yet, so a one-shot seek would be lost. Clear the Swift-side copy now
            // that the per-load bootstrap has carried the value into the page.
            YouTubeWatchWebView.shared.pendingSeek = nil

            // Silent while a freed video is shown again (ADR-0074).
            let savedVolume = YouTubeWatchWebView.shared.documentTargetVolume
            webView.evaluateJavaScript(
                """
                (function() {
                    window.__spectoTargetVolume = \(savedVolume);
                    if (typeof window.__spectoApplyTargetVolumeToAllMedia === 'function') {
                        window.__spectoApplyTargetVolumeToAllMedia();
                    } else {
                        const video = document.querySelector('video');
                        if (video) {
                            if (\(savedVolume) <= 0) {
                                video.muted = true;
                                video.volume = 0;
                            } else {
                                video.volume = \(savedVolume);
                                video.muted = false;
                            }
                        }
                    }
                    if (window.__spectoExtractVideo) { window.__spectoExtractVideo(); }
                })();
                """,
                completionHandler: nil
            )
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            YouTubeWatchWebView.shared.handleDocumentNavigationFailure(navigation, webView: webView, error: error)
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            YouTubeWatchWebView.shared.handleDocumentNavigationFailure(navigation, webView: webView, error: error)
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            DiagnosticsLogger.player.error("YouTube watch WebView content process terminated, recovering")
            let resumeAt = YouTubeWatchWebView.shared.pendingSeekForActiveNavigation()
            guard YouTubeWatchWebView.shared.beginContentProcessRecovery(webView: webView) else { return }
            self.playerService.recoverAfterWebContentProcessTermination(
                resumeAtOverride: resumeAt
            )
        }
    }
}

extension YouTubeWatchWebView {
    /// Whether a subframe of the watch page may load `url`.
    ///
    /// A live stream's watch page embeds YouTube's own chat as a `/live_chat`
    /// (or `/live_chat_replay`) iframe: a second YouTube document that polls
    /// and renders chat inside the hidden page. Specto's chat panel reads the
    /// same messages from the API, so that iframe only costs memory, CPU and
    /// a duplicate poll. Every other subframe loads as before.
    static func subframeNavigationPolicy(for url: URL?) -> WKNavigationActionPolicy {
        guard let url,
              let host = url.host?.lowercased(),
              host == "youtube.com" || host.hasSuffix(".youtube.com"),
              url.path.hasPrefix("/live_chat")
        else { return .allow }
        return .cancel
    }

    private static func refusesShortsPageRedirect(in webView: WKWebView) -> Bool {
        #if os(macOS)
            webView.configuration.websiteDataStore.isPersistent
        #else
            true
        #endif
    }

    func decideNavigationPolicy(
        webView: WKWebView,
        navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        guard navigationAction.targetFrame?.isMainFrame == true else {
            decisionHandler(
                navigationAction.targetFrame == nil
                    ? .allow
                    : Self.subframeNavigationPolicy(for: navigationAction.request.url)
            )
            return
        }

        #if os(iOS) || os(macOS)
            // The watch page of a signed-in viewer's short, sent to YouTube's Shorts page. It is
            // refused as below; the video then plays without the account (ADR-0080, ADR-0084).
            // On the Mac only the account's own page: a page without cookies keeps the rules
            // below, as before (ADR-0084).
            if let videoId = self.currentVideoId,
               Self.refusesShortsPageRedirect(in: webView),
               WebPlaybackDocumentGeneration.isShortsPage(
                   navigationAction.request.url,
                   playbackHost: "www.youtube.com",
                   videoID: videoId
               )
            {
                if webView.configuration.websiteDataStore.isPersistent, let player = self.coordinator?.playerService {
                    ShortsPageRedirect.playSignedOut(videoId: videoId, player: player)
                }
                decisionHandler(.cancel)
                return
            }
        #endif

        if WebPlaybackDocumentGeneration.isInternalBlankNavigation(navigationAction.request.url) {
            decisionHandler(
                self.documentGeneration.ownsBlankNavigation(navigationAction.request.url)
                    ? .allow
                    : .cancel
            )
            return
        }

        if WebPlaybackDocumentGeneration.isFragmentOnlyNavigation(
            from: webView.url,
            to: navigationAction.request.url
        ) {
            self.webKitManager?.extensionHostWebViewWillNavigate(
                webView,
                to: navigationAction.request.url
            )
            decisionHandler(.allow)
            return
        }

        if self.documentGeneration.pendingGeneration != nil {
            decisionHandler(.cancel)
            return
        }

        if let inFlightGeneration = self.documentGeneration.inFlightGeneration {
            guard WebPlaybackDocumentGeneration.requestBelongsToNavigationChain(
                navigationAction.request,
                currentURL: webView.url,
                generation: inFlightGeneration,
                playbackHost: "www.youtube.com",
                committedIntermediaryGeneration: self.documentGeneration.committedIntermediaryGeneration
            ) else {
                decisionHandler(.cancel)
                return
            }
            if WebPlaybackDocumentGeneration.generation(from: navigationAction.request.url)
                != inFlightGeneration
            {
                if WebPlaybackDocumentGeneration.shouldAllowTrustedIntermediaryFormSubmission(
                    navigationAction.request,
                    currentURL: webView.url,
                    generation: inFlightGeneration,
                    playbackHost: "www.youtube.com",
                    committedIntermediaryGeneration: self.documentGeneration
                        .committedIntermediaryGeneration
                ) {
                    self.webKitManager?.extensionHostWebViewWillNavigate(
                        webView,
                        to: navigationAction.request.url
                    )
                    decisionHandler(.allow)
                    return
                }
                decisionHandler(.cancel)
                self.continuationGenerationsAwaitingStart.insert(inFlightGeneration)
                if let boundRequest = WebPlaybackDocumentGeneration.requestByBindingGeneration(
                    navigationAction.request,
                    generation: inFlightGeneration
                ) {
                    Task { @MainActor in
                        self.startBoundNavigationContinuation(
                            on: webView,
                            request: YouTubeEmbedPlayer.withSpectoRefererIfEmbed(boundRequest),
                            generation: inFlightGeneration
                        )
                    }
                }
                return
            }
            self.webKitManager?.extensionHostWebViewWillNavigate(
                webView,
                to: navigationAction.request.url
            )
            decisionHandler(.allow)
            return
        }

        decisionHandler(.cancel)
    }
}
