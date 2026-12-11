import WebKit

// MARK: - Document Volume

extension YouTubeWatchWebView {
    /// The volume pages get: none while a freed video is shown again silent
    /// (ADR-0074), the player's otherwise.
    var documentTargetVolume: Double {
        self.installsSilentDocuments ? 0 : self.coordinator?.playerService.volume ?? 1.0
    }

    /// Loads the video again at `seconds` in a page that starts silent
    /// (ADR-0074): the paused video shows again where it was.
    func reloadVideoSilently(videoId: String, resumeAt seconds: Double?) {
        self.silencesNextDocument = true
        self.reloadVideo(videoId: videoId, resumeAt: seconds)
    }

    /// Installs the document scripts again with the current volume and any
    /// seek still waiting for the document that is loading.
    func refreshDocumentUserScripts(on webView: WKWebView) {
        let targetVolume = self.documentTargetVolume
        let scriptGeneration = self.documentGeneration.userScriptGeneration
        let pendingSeek: Double? = if self.documentGeneration.pendingGeneration != nil
            || self.documentGeneration.inFlightGeneration != nil
        {
            self.pendingSeek
        } else {
            nil
        }
        self.installUserScripts(
            on: webView.configuration.userContentController,
            targetVolume: targetVolume,
            documentGeneration: scriptGeneration,
            pendingSeek: pendingSeek,
            pendingSeekVideoId: pendingSeek == nil ? nil : self.currentVideoId,
            pendingSeekAttemptID: pendingSeek == nil
                ? nil
                : self.pendingSeekAttemptIDsByGeneration[scriptGeneration]
        )
    }
}
