import WebKit

extension YouTubeWatchWebView {
    private var activePlaybackVideoId: String? {
        self.coordinator?.playerService.currentVideo?.videoId ?? self.currentVideoId
    }

    func pendingSeekForActiveNavigation() -> Double? {
        let generation = self.documentGeneration.pendingGeneration
            ?? self.documentGeneration.inFlightGeneration
            ?? self.documentGeneration.currentGeneration
        return Self.recoverySeek(
            candidate: self.pendingSeeksByGeneration[generation],
            candidateVideoId: self.pendingSeekVideoIdsByGeneration[generation],
            activeVideoId: self.activePlaybackVideoId
        )
    }

    nonisolated static func recoverySeek(
        candidate: Double?,
        candidateVideoId: String?,
        activeVideoId: String?
    ) -> Double? {
        guard let activeVideoId, candidateVideoId == activeVideoId else { return nil }
        return candidate
    }

    @discardableResult
    func beginPendingSeekAttempt(generation: UInt64) -> UInt64 {
        self.nextPendingSeekAttemptID &+= 1
        self.pendingSeekAttemptIDsByGeneration[generation] = self.nextPendingSeekAttemptID
        self.cancelledPendingSeekGenerations.remove(generation)
        return self.nextPendingSeekAttemptID
    }

    @discardableResult
    func completePendingSeek(
        generation: UInt64,
        attemptID: UInt64,
        target: Double? = nil,
        videoId: String? = nil
    ) -> Bool {
        guard let currentTarget = self.pendingSeeksByGeneration[generation] else { return false }
        guard self.pendingSeekAttemptIDsByGeneration[generation] == attemptID else { return false }
        if let target,
           currentTarget != target
        {
            return false
        }
        let currentVideoId = self.pendingSeekVideoIdsByGeneration[generation]
        if let videoId, currentVideoId != videoId {
            return false
        }
        self.pendingSeeksByGeneration.removeValue(forKey: generation)
        self.pendingSeekVideoIdsByGeneration.removeValue(forKey: generation)
        self.pendingSeekAttemptIDsByGeneration.removeValue(forKey: generation)
        self.pendingSeekRetryCounts.removeValue(forKey: generation)
        self.directSeekGenerations.remove(generation)
        if self.pendingSeek == currentTarget {
            self.pendingSeek = nil
        }
        for (key, var navigation) in self.documentNavigations
            where navigation.generation == generation
        {
            navigation.pendingSeek = nil
            self.documentNavigations[key] = navigation
        }
        if let webView = self.webView {
            webView.evaluateJavaScript(
                Self.pendingSeekCompletionScript(
                    documentGeneration: generation,
                    attemptID: attemptID,
                    target: currentTarget,
                    videoId: currentVideoId
                ),
                completionHandler: nil
            )
        }
        return true
    }

    func seekWithRecovery(to seconds: Double) {
        self.pendingSeek = seconds
        let generation = self.documentGeneration.pendingGeneration
            ?? self.documentGeneration.inFlightGeneration
            ?? self.documentGeneration.currentGeneration
        self.pendingSeeksByGeneration[generation] = seconds
        let videoId = self.coordinator?.playerService.currentVideo?.videoId ?? self.currentVideoId
        if let videoId {
            self.pendingSeekVideoIdsByGeneration[generation] = videoId
        }
        self.directSeekGenerations.insert(generation)
        self.pendingSeekRetryCounts[generation] = 0
        self.beginPendingSeekAttempt(generation: generation)
        for (key, var navigation) in self.documentNavigations
            where navigation.generation == generation
        {
            navigation.pendingSeek = seconds
            self.documentNavigations[key] = navigation
        }
        guard let webView = self.webView else { return }
        if self.documentGeneration.pendingGeneration != nil
            || self.documentGeneration.inFlightGeneration != nil
        {
            let targetVolume = self.coordinator?.playerService.volume ?? 1.0
            self.installUserScripts(
                on: webView.configuration.userContentController,
                targetVolume: targetVolume,
                documentGeneration: generation,
                pendingSeek: seconds,
                pendingSeekVideoId: self.pendingSeekVideoIdsByGeneration[generation],
                pendingSeekAttemptID: self.pendingSeekAttemptIDsByGeneration[generation]
            )
        }
        guard let attemptID = self.pendingSeekAttemptIDsByGeneration[generation] else { return }
        let videoIdLiteral = WebPlaybackDocumentGeneration.javaScriptStringLiteral(
            self.pendingSeekVideoIdsByGeneration[generation]
        )
        webView.evaluateJavaScript(
            Self.seekWithRecoveryScript(
                documentGeneration: generation,
                target: seconds,
                videoIdLiteral: videoIdLiteral,
                attemptID: attemptID
            ),
            completionHandler: nil
        )
    }

    nonisolated static func seekWithRecoveryScript(
        documentGeneration: UInt64,
        target: Double,
        videoIdLiteral: String,
        attemptID: UInt64
    ) -> String {
        """
        (function() {
            if (window.__spectoDocumentGeneration !== \(documentGeneration)) { return false; }
            window.__spectoPendingSeek = \(target);
            window.__spectoPendingSeekVideoId = \(videoIdLiteral);
            window.__spectoPendingSeekWaits = 0;
            window.__spectoPendingSeekApplied = false;
            window.__spectoPendingSeekFailed = false;
            window.__spectoPendingSeekAttempt = \(attemptID);
            window.__spectoPendingSeekInFlightAttempt = null;

            const video = document.querySelector('video');
            \(PlaybackAdDetectionScript.detection)
            const isAd = isAdShowing();
            const expectedVideoId = \(videoIdLiteral);
            if (isAd || !video || video.readyState < 1 || !video.currentSrc) { return 'armed'; }
            if (expectedVideoId && (video.__spectoBoundVideoId || '') !== expectedVideoId) { return 'armed'; }
            if (!video.seekable || video.seekable.length === 0) { return 'armed'; }
            // A rewindable live stream reports positions within its seekable
            // window; a video's are absolute.
            const liveOffset = typeof window.__spectoLiveWindowStart === 'number'
                ? video.seekable.start(0) : 0;
            video.currentTime = liveOffset + \(target);
            return 'seeked';
        })();
        """
    }

    func cancelPendingRecoverySeek() {
        let generations = Set([
            self.documentGeneration.currentGeneration,
            self.documentGeneration.inFlightGeneration,
            self.documentGeneration.pendingGeneration,
        ].compactMap(\.self))
        let provisionalGenerations = Set([
            self.documentGeneration.inFlightGeneration,
            self.documentGeneration.pendingGeneration,
        ].compactMap(\.self))
        self.cancelledPendingSeekGenerations.formUnion(provisionalGenerations)

        self.pendingSeek = nil
        self.pendingSeeksByGeneration.removeAll()
        self.pendingSeekVideoIdsByGeneration.removeAll()
        self.pendingSeekAttemptIDsByGeneration.removeAll()
        self.pendingSeekRetryCounts.removeAll()
        self.directSeekGenerations.removeAll()
        for (key, var navigation) in self.documentNavigations {
            navigation.pendingSeek = nil
            self.documentNavigations[key] = navigation
        }

        guard let webView = self.webView else { return }
        for generation in generations {
            webView.evaluateJavaScript(
                Self.pendingSeekCancellationScript(documentGeneration: generation),
                completionHandler: nil
            )
        }
    }

    nonisolated static func pendingSeekCancellationScript(documentGeneration: UInt64) -> String {
        """
        (function() {
            if (window.__spectoDocumentGeneration !== \(documentGeneration)) { return false; }
            window.__spectoPendingSeek = null;
            window.__spectoPendingSeekVideoId = null;
            window.__spectoPendingSeekWaits = 0;
            window.__spectoPendingSeekApplied = false;
            window.__spectoPendingSeekFailed = false;
            window.__spectoPendingSeekResultTarget = null;
            window.__spectoPendingSeekResultVideoId = null;
            window.__spectoPendingSeekAttempt = (window.__spectoPendingSeekAttempt || 0) + 1;
            window.__spectoPendingSeekInFlightAttempt = null;
            return true;
        })();
        """
    }

    nonisolated static func pendingSeekCompletionScript(
        documentGeneration: UInt64,
        attemptID: UInt64,
        target: Double,
        videoId: String?
    ) -> String {
        let videoIdLiteral = WebPlaybackDocumentGeneration.javaScriptStringLiteral(videoId)
        return """
        (function() {
            if (window.__spectoDocumentGeneration !== \(documentGeneration)) { return false; }
            if (window.__spectoPendingSeekAttempt !== \(attemptID)) { return false; }
            if (window.__spectoPendingSeek !== \(target)) { return false; }
            if (window.__spectoPendingSeekVideoId !== \(videoIdLiteral)) { return false; }
            window.__spectoPendingSeek = null;
            window.__spectoPendingSeekVideoId = null;
            window.__spectoPendingSeekWaits = 0;
            window.__spectoPendingSeekApplied = false;
            window.__spectoPendingSeekFailed = false;
            window.__spectoPendingSeekResultTarget = null;
            window.__spectoPendingSeekResultVideoId = null;
            window.__spectoPendingSeekAttempt = (window.__spectoPendingSeekAttempt || 0) + 1;
            window.__spectoPendingSeekInFlightAttempt = null;
            return true;
        })();
        """
    }

    @discardableResult
    func retryPendingSeek(
        generation: UInt64,
        target acknowledgedTarget: Double,
        videoId acknowledgedVideoId: String,
        attemptID acknowledgedAttemptID: UInt64
    ) -> Bool {
        guard self.pendingSeekVideoIdsByGeneration[generation] == acknowledgedVideoId,
              self.pendingSeekAttemptIDsByGeneration[generation] == acknowledgedAttemptID,
              acknowledgedVideoId == self.activePlaybackVideoId,
              let target = self.pendingSeeksByGeneration[generation],
              target == acknowledgedTarget
        else {
            return false
        }
        let retryCount = (self.pendingSeekRetryCounts[generation] ?? 0) + 1
        guard retryCount <= 3 else {
            self.completePendingSeek(
                generation: generation,
                attemptID: acknowledgedAttemptID,
                target: target,
                videoId: acknowledgedVideoId
            )
            return true
        }
        self.pendingSeekRetryCounts[generation] = retryCount
        self.beginPendingSeekAttempt(generation: generation)
        self.injectPendingSeekIfNeeded(generation: generation)
        return false
    }

    func injectPendingSeekIfNeeded(generation: UInt64, webView: WKWebView? = nil) {
        guard let target = self.pendingSeeksByGeneration[generation],
              let targetWebView = webView ?? self.webView
        else { return }
        let videoIdLiteral = WebPlaybackDocumentGeneration.javaScriptStringLiteral(
            self.pendingSeekVideoIdsByGeneration[generation]
        )
        guard let attemptID = self.pendingSeekAttemptIDsByGeneration[generation] else { return }
        targetWebView.evaluateJavaScript("""
            if (window.__spectoDocumentGeneration === \(generation)) {
                window.__spectoPendingSeek = \(target);
                window.__spectoPendingSeekVideoId = \(videoIdLiteral);
                window.__spectoPendingSeekWaits = 0;
                window.__spectoPendingSeekApplied = false;
                window.__spectoPendingSeekFailed = false;
                window.__spectoPendingSeekAttempt = \(attemptID);
                window.__spectoPendingSeekInFlightAttempt = null;
            }
        """, completionHandler: nil)
    }

    func discardPendingSeekIfActiveVideoChanged(generation: UInt64) {
        guard let expectedVideoId = self.pendingSeekVideoIdsByGeneration[generation],
              Self.shouldDiscardPendingSeek(
                  expectedVideoId: expectedVideoId,
                  activeVideoId: self.activePlaybackVideoId
              )
        else { return }
        self.completePendingSeek(
            generation: generation,
            attemptID: self.pendingSeekAttemptIDsByGeneration[generation] ?? 0,
            target: self.pendingSeeksByGeneration[generation],
            videoId: expectedVideoId
        )
    }

    nonisolated static func shouldDiscardPendingSeek(
        expectedVideoId: String,
        activeVideoId: String?
    ) -> Bool {
        guard let activeVideoId else { return false }
        return activeVideoId != expectedVideoId
    }
}
