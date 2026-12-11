import Foundation

// MARK: - Lighter Video Player

extension YouTubeWatchWebView {
    /// A page for the video web view to load.
    struct PlaybackPage {
        let url: URL
        let request: URLRequest
        let isEmbed: Bool
    }

    /// Picks the page that document `generation` loads for `videoId`: the embed
    /// page when the Lighter Video Player is on and the embed player hasn't
    /// refused this video this session, the watch page otherwise (ADR-0075).
    /// An embed also starts the watchdog that hands a stalled embed to the
    /// watch page.
    func beginPlaybackPage(
        videoId: String,
        generation: UInt64,
        start: Double?,
        lighterPlayerEnabled: Bool
    ) -> PlaybackPage? {
        self.embedWatchdog?.cancel()
        self.embedWatchdog = nil
        let embedURL = self.embedSession.usesEmbed(for: videoId, isEnabled: lighterPlayerEnabled)
            ? YouTubeEmbedPlayer.embedURL(videoId: videoId, documentGeneration: generation, start: start)
            : nil
        self.embedSession.beginLoad(generation: generation, videoId: videoId, asEmbed: embedURL != nil)
        if let embedURL {
            self.startEmbedWatchdog(generation: generation)
            return PlaybackPage(url: embedURL, request: YouTubeEmbedPlayer.request(for: embedURL), isEmbed: true)
        }
        guard let watchURL = Self.watchURL(videoId: videoId, documentGeneration: generation) else { return nil }
        return PlaybackPage(url: watchURL, request: URLRequest(url: watchURL), isEmbed: false)
    }

    /// Embed document `generation` has media to play: the watchdog stands down.
    func noteEmbedReadyMedia(generation: UInt64) {
        self.embedSession.noteReadyMedia(generation: generation)
    }

    /// The embed in document `generation` refused its video, or never started
    /// it: load the watch page instead, and keep the video there for the rest
    /// of the session. Ignored unless that embed is the current video's active
    /// or loading document.
    func fallBackToWatchPage(fromEmbed generation: UInt64, refusal: YouTubeEmbedRefusal) {
        guard let videoId = self.currentVideoId,
              self.embedSession.shouldFallBack(
                  afterRefusalFrom: generation,
                  currentVideoId: videoId,
                  documentGeneration: self.documentGeneration
              )
        else { return }
        // Read before recordRefusal clears the embed document.
        let resumeAt = self.embedSession.fallbackResumePosition(
            loadStart: self.pendingSeeksByGeneration[generation],
            contentPosition: self.coordinator?.playerService.interruptionResumeAt(for: videoId)
        )
        self.embedSession.recordRefusal(videoId: videoId)
        self.logger.info(
            "Lighter Video Player: \(videoId) won't play as an embed (\(refusal.logDescription)); loading the watch page"
        )
        if self.installsSilentDocuments {
            // A freed paused video reloading for display (ADR-0074): the
            // watch page stays silent until play, as the embed was.
            self.reloadVideoSilently(videoId: videoId, resumeAt: resumeAt)
        } else {
            self.reloadVideo(videoId: videoId, resumeAt: resumeAt)
        }
    }

    private func startEmbedWatchdog(generation: UInt64) {
        self.embedWatchdog = Task { @MainActor [weak self] in
            try? await Task.sleep(for: YouTubeEmbedPlayer.watchdogDelay)
            guard !Task.isCancelled,
                  let self,
                  self.embedSession.shouldFallBackAtWatchdog(
                      generation: generation,
                      currentVideoId: self.currentVideoId,
                      documentGeneration: self.documentGeneration
                  )
            else { return }
            self.fallBackToWatchPage(fromEmbed: generation, refusal: .watchdog)
        }
    }

    /// The document generation of an `EMBED_ERROR` message Specto should act
    /// on, or nil. Like every bridge message it must come from the video web
    /// view (and, checked apart with `acceptsBridgeSource`, its main frame on
    /// www.youtube.com). Unlike the others, it is also taken from the document
    /// still loading: the embed page can refuse before WebKit reports its
    /// navigation committed.
    nonisolated static func embedRefusalGeneration(
        rawDocumentGeneration: Any?,
        sourceWebView: AnyObject?,
        currentWebView: AnyObject?,
        documentGeneration: WebPlaybackDocumentGeneration
    ) -> UInt64? {
        guard let sourceWebView,
              let currentWebView,
              sourceWebView === currentWebView,
              let generation = WebPlaybackDocumentGeneration.decode(rawDocumentGeneration),
              documentGeneration.accepts(generation: generation)
              || documentGeneration.inFlightGeneration == generation
        else { return nil }
        return generation
    }
}
