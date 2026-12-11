import Foundation

// MARK: - YouTubeEmbedPlayer

/// The Lighter Video Player (ADR-0075): YouTube's embed page, instead of the
/// full watch page, as the hidden document that plays a video.
///
/// The embed page has the same `#movie_player` element and player API as the
/// watch page, so Specto's bridge (state, quality, captions, audio tracks,
/// rate, volume, ad detection) works on it unchanged. It leaves out the watch
/// page's JavaScript application, which halves the app's memory while a video
/// plays and starts the video about half a second sooner. A video the embed
/// player refuses plays on the watch page instead, for the rest of the session.
enum YouTubeEmbedPlayer {
    static let host = "www.youtube.com"

    /// The Referer sent with every embed load. The embed player refuses every
    /// video without one ("Error 153") and every video when it claims to be
    /// youtube.com ("Error 152-4"); an app origin is accepted. It names
    /// Specto, so YouTube can see these plays (ADR-0075).
    static let referer = "https://com.czubaker.specto/"

    /// How long an embed may go without ready media before the watch page takes
    /// over: a refusal the page script missed, or an embed that never starts.
    static let watchdogDelay: Duration = .seconds(12)

    /// The bridge message type the embed page script posts for a refusal.
    static let refusalMessageType = "EMBED_ERROR"

    /// YouTube video IDs, which the embed URL carries in its path.
    static func isValidVideoID(_ videoId: String) -> Bool {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        return !videoId.isEmpty
            && videoId.unicodeScalars.allSatisfy { $0.isASCII && allowed.contains($0) }
    }

    /// The embed page for `videoId`, starting at `start` seconds when given.
    ///
    /// - `controls=0`, `rel=0`, `iv_load_policy=3`, `fs=0`: YouTube builds no
    ///   control bar, related shelf, annotations, end screen or full-screen
    ///   button, which Specto would hide anyway.
    /// - `disablekb=1`: YouTube's in-page shortcuts don't compete with Specto's.
    /// - `v=`: ignored by the embed player, but the shared ad detection reads
    ///   the content video's ID from it, as on the watch page.
    /// - The document generation goes in the query and the fragment, as for
    ///   the watch page.
    static func embedURL(videoId: String, documentGeneration: UInt64, start: Double? = nil) -> URL? {
        guard self.isValidVideoID(videoId) else { return nil }
        var components = URLComponents()
        components.scheme = "https"
        components.host = self.host
        components.path = "/embed/\(videoId)"
        var items = [
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "enablejsapi", value: "1"),
            URLQueryItem(name: "playsinline", value: "1"),
            URLQueryItem(name: "controls", value: "0"),
            URLQueryItem(name: "rel", value: "0"),
            URLQueryItem(name: "iv_load_policy", value: "3"),
            URLQueryItem(name: "disablekb", value: "1"),
            URLQueryItem(name: "fs", value: "0"),
        ]
        if let start, start.isFinite, start >= 1, start < Double(Int.max) {
            items.append(URLQueryItem(name: "start", value: String(Int(start))))
        }
        items.append(URLQueryItem(name: "v", value: videoId))
        items.append(URLQueryItem(
            name: WebPlaybackDocumentGeneration.urlQueryKey,
            value: String(documentGeneration)
        ))
        components.queryItems = items
        components.fragment = "\(WebPlaybackDocumentGeneration.urlQueryKey)=\(documentGeneration)"
        return components.url
    }

    /// The top-level request for an embed page, with Specto's Referer.
    static func request(for url: URL) -> URLRequest {
        var request = URLRequest(url: url)
        request.setValue(self.referer, forHTTPHeaderField: "Referer")
        return request
    }

    /// Runs at document start in every page of the video web view, and acts
    /// only on an embed page: it reports a refusal as `EMBED_ERROR` so Specto
    /// can load the watch page instead.
    ///
    /// A refused embed (embedding turned off by the owner, "only on YouTube"
    /// age gates, a removed recording) never reaches the player API and shows
    /// no error element: the reason is only in the page's inline config,
    /// `ytcfg PLAYER_VARS.embedded_player_response.previewPlayabilityStatus`.
    /// The script reads that first, then the player's own playability status,
    /// then the error screen, and also listens to the player's `onError`. It
    /// stops once the video plays, after 15 s, or after one report.
    static let refusalScript = """
    (function() {
        'use strict';
        if (location.pathname.indexOf('/embed/') !== 0) { return; }
        const bridge = window.webkit && window.webkit.messageHandlers
            && window.webkit.messageHandlers.youtubePlayer;
        if (!bridge) { return; }
        let reported = false;
        function report(payload) {
            if (reported) { return; }
            reported = true;
            payload.type = '\(Self.refusalMessageType)';
            payload.documentGeneration = window.__spectoDocumentGeneration;
            try { bridge.postMessage(payload); } catch (e) {}
        }
        function textOf(node) {
            if (!node) { return ''; }
            if (typeof node === 'string') { return node; }
            if (node.simpleText) { return node.simpleText; }
            if (Array.isArray(node.runs)) {
                return node.runs.map(function(run) { return run.text || ''; }).join('');
            }
            return '';
        }
        function player() { return document.getElementById('movie_player'); }
        function previewStatus() {
            try {
                const vars = window.ytcfg && typeof window.ytcfg.get === 'function'
                    ? window.ytcfg.get('PLAYER_VARS') : null;
                const embedded = vars && vars.embedded_player_response
                    ? JSON.parse(vars.embedded_player_response) : null;
                return embedded && embedded.previewPlayabilityStatus;
            } catch (e) {
                return null;
            }
        }
        function checkPlayability(source) {
            if (reported) { return true; }
            const preview = previewStatus();
            if (preview && preview.status && preview.status !== 'OK') {
                const screen = preview.errorScreen || {};
                const interstitial = screen.playerInterstitialRenderer
                    && screen.playerInterstitialRenderer.content
                    && screen.playerInterstitialRenderer.content.interstitialViewModel;
                const legacy = screen.playerErrorMessageRenderer;
                report({
                    source: 'preview',
                    status: String(preview.status),
                    reason: preview.reason
                        || (interstitial && interstitial.description && interstitial.description.content)
                        || textOf(legacy && legacy.reason) || ''
                });
                return true;
            }
            const p = player();
            let response = null;
            try {
                response = p && typeof p.getPlayerResponse === 'function' ? p.getPlayerResponse() : null;
            } catch (e) {}
            const status = response && response.playabilityStatus;
            if (status && status.status && status.status !== 'OK') {
                const renderer = status.errorScreen && status.errorScreen.playerErrorMessageRenderer;
                report({
                    source: source,
                    status: String(status.status),
                    reason: status.reason || textOf(renderer && renderer.reason)
                });
                return true;
            }
            const error = document.querySelector('.ytp-error');
            if (error && getComputedStyle(error).display !== 'none') {
                report({
                    source: 'dom',
                    status: 'DOM_ERROR',
                    reason: (error.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 300)
                });
                return true;
            }
            return false;
        }
        function hookPlayer() {
            const p = player();
            if (!p || typeof p.addEventListener !== 'function') { return; }
            if (p.__spectoEmbedHooked) { return; }
            p.__spectoEmbedHooked = true;
            try {
                p.addEventListener('onError', function(code) {
                    const number = Number(code && code.data !== undefined ? code.data : code);
                    if (!checkPlayability('onError')) {
                        report({
                            source: 'onError',
                            status: 'PLAYER_ERROR',
                            code: Number.isFinite(number) ? number : null,
                            reason: ''
                        });
                    }
                });
            } catch (e) {}
        }
        let checks = 0;
        const timer = setInterval(function() {
            checks += 1;
            hookPlayer();
            const video = document.querySelector('video');
            const playing = video && video.readyState >= 2 && video.currentTime > 0;
            if (checkPlayability('poll') || playing || checks > 60) {
                clearInterval(timer);
            }
        }, 250);
    })();
    """

    /// `request` with Specto's Referer when it loads an embed page. A load
    /// that comes back to the embed after a consent or sign-in page would
    /// otherwise carry that page as its Referer, and the embed would refuse.
    static func withSpectoRefererIfEmbed(_ request: URLRequest) -> URLRequest {
        guard self.isEmbedURL(request.url) else { return request }
        var request = request
        request.setValue(self.referer, forHTTPHeaderField: "Referer")
        return request
    }

    static func isEmbedURL(_ url: URL?) -> Bool {
        guard let url,
              url.scheme?.lowercased() == "https",
              url.host?.lowercased() == self.host
        else { return false }
        return url.path.hasPrefix("/embed/")
    }
}

// MARK: - YouTubeEmbedRefusal

/// Why the embed player won't play a video, as the embed page script reports it.
struct YouTubeEmbedRefusal: Equatable, Sendable {
    /// Where the page found it: `preview` (the page's own config), `poll` or
    /// `onError` (the player API), `dom` (the error screen), or `watchdog`.
    let source: String
    /// YouTube's playability status (`UNPLAYABLE`, `LOGIN_REQUIRED`, `ERROR`,
    /// …), or `PLAYER_ERROR`, `DOM_ERROR`, `TIMEOUT`.
    let status: String
    let reason: String
    /// The player's `onError` code, when that is all there is.
    let code: Int?

    /// The embed produced no media before the watchdog ran out.
    static let watchdog = YouTubeEmbedRefusal(source: "watchdog", status: "TIMEOUT", reason: "", code: nil)

    init(source: String, status: String, reason: String, code: Int?) {
        self.source = source
        self.status = status
        self.reason = reason
        self.code = code
    }

    /// Reads an `EMBED_ERROR` bridge message. Nil for a message that doesn't
    /// say the video was refused.
    init?(body: [String: Any]) {
        guard body["type"] as? String == YouTubeEmbedPlayer.refusalMessageType,
              let status = (body["status"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !status.isEmpty,
              status.uppercased() != "OK"
        else { return nil }
        self.status = status
        self.source = (body["source"] as? String) ?? "page"
        self.reason = String(((body["reason"] as? String) ?? "").prefix(300))
        if let number = body["code"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
            let value = number.doubleValue
            self.code = value.isFinite && value.rounded() == value && abs(value) < 1_000_000 ? Int(value) : nil
        } else {
            self.code = nil
        }
    }

    /// For the log: never carries account data, only YouTube's status text.
    var logDescription: String {
        var parts = ["\(self.source): \(self.status)"]
        if let code {
            parts.append("code \(code)")
        }
        if !self.reason.isEmpty {
            parts.append(self.reason)
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - YouTubeEmbedSession

/// Which videos load as an embed this session, and when an embed hands its
/// video over to the watch page.
///
/// A video the embed player refused once stays on the watch page until Specto
/// quits, so replaying it doesn't pay for the refusal twice.
struct YouTubeEmbedSession: Equatable, Sendable {
    private(set) var refusedVideoIDs: Set<String> = []
    /// The newest document's generation, when it was loaded as an embed.
    private(set) var embedGeneration: UInt64?
    /// The video that embed document was loaded for.
    private(set) var embedVideoId: String?
    private var hasReadyMedia = false

    /// Whether the next load of `videoId` uses the embed page.
    func usesEmbed(for videoId: String, isEnabled: Bool) -> Bool {
        isEnabled && !self.refusedVideoIDs.contains(videoId)
    }

    /// Records the document a load starts. A watch-page load clears it.
    mutating func beginLoad(generation: UInt64, videoId: String, asEmbed: Bool) {
        self.embedGeneration = asEmbed ? generation : nil
        self.embedVideoId = asEmbed ? videoId : nil
        self.hasReadyMedia = false
    }

    /// The embed document `generation` has media to play: the watchdog stands down.
    mutating func noteReadyMedia(generation: UInt64) {
        guard self.embedGeneration == generation else { return }
        self.hasReadyMedia = true
    }

    /// Where the watch page resumes when the current embed falls back. Before
    /// the embed had media it's where the load meant to start (`loadStart`).
    /// After that, the player error came mid-video, so it's where the content
    /// had got to (`contentPosition`), when known.
    func fallbackResumePosition(loadStart: Double?, contentPosition: Double?) -> Double? {
        if self.hasReadyMedia, let contentPosition {
            return contentPosition
        }
        return loadStart
    }

    /// Whether a refusal from document `generation` should send the current
    /// video to the watch page: the document is the embed loaded for that
    /// video, and it's the active document, or the one still loading.
    func shouldFallBack(
        afterRefusalFrom generation: UInt64,
        currentVideoId: String?,
        documentGeneration: WebPlaybackDocumentGeneration
    ) -> Bool {
        guard let currentVideoId,
              self.embedGeneration == generation,
              self.embedVideoId == currentVideoId,
              !self.refusedVideoIDs.contains(currentVideoId)
        else { return false }
        return documentGeneration.accepts(generation: generation)
            || documentGeneration.inFlightGeneration == generation
    }

    /// Whether the watchdog for document `generation` should send the video
    /// to the watch page: that embed is the active document and never had
    /// media to play.
    func shouldFallBackAtWatchdog(
        generation: UInt64,
        currentVideoId: String?,
        documentGeneration: WebPlaybackDocumentGeneration
    ) -> Bool {
        guard !self.hasReadyMedia,
              documentGeneration.accepts(generation: generation)
        else { return false }
        return self.shouldFallBack(
            afterRefusalFrom: generation,
            currentVideoId: currentVideoId,
            documentGeneration: documentGeneration
        )
    }

    /// The embed player refused `videoId`: it plays on the watch page from now on.
    mutating func recordRefusal(videoId: String) {
        self.refusedVideoIDs.insert(videoId)
        if self.embedVideoId == videoId {
            self.beginLoad(generation: 0, videoId: videoId, asEmbed: false)
        }
    }
}
