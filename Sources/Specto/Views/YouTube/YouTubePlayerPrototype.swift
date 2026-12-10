import AppKit
import Foundation
import WebKit

// MARK: - YouTubePlayerPrototype

/// EXPERIMENT (proto/embed-player): alternative pages for the YouTube video
/// web view, chosen at launch by `SPECTO_PLAYER` (environment) or the
/// `-SpectoPlayer <mode>` launch argument.
///
/// - `watch` (or unset): today's full `www.youtube.com/watch` page.
/// - `embed`: `www.youtube.com/embed/<id>` as the top-level document. A video
///   the embed player refuses falls back to the watch page for the session.
/// - `lite`: the watch page with its heavy parts (related, comments, chat,
///   guide, thumbnails) blocked by a content rule list and `display: none`.
///
/// Not for merging. Any explicit mode also turns on `ProtoTrace`, a JSON-lines
/// trace in the container's tmp folder, and `ProtoBench`, a distributed
/// notification hook that drives playback for measurement.
enum YouTubePlayerPrototype {
    enum Mode: String {
        case watch
        case embed
        case lite
    }

    nonisolated static let configuredValue: String? = {
        let environment = ProcessInfo.processInfo.environment
        if let value = environment["SPECTO_PLAYER"], !value.isEmpty { return value.lowercased() }
        return UserDefaults.standard.string(forKey: "SpectoPlayer")?.lowercased()
    }()

    nonisolated static let mode: Mode = configuredValue.flatMap(Mode.init(rawValue:)) ?? .watch

    /// Tracing and the bench hook run only when a mode was named explicitly.
    nonisolated static let isExplicit: Bool = configuredValue != nil

    nonisolated static func setting(_ name: String, default defaultValue: String) -> String {
        if let value = ProcessInfo.processInfo.environment[name], !value.isEmpty { return value }
        let key = name.split(separator: "_").map { $0.capitalized }.joined()
        return UserDefaults.standard.string(forKey: key) ?? defaultValue
    }

    /// Embed parameter set: `min`, `lean` (default) or `controls`.
    nonisolated static let embedParams: String = setting("SPECTO_EMBED_PARAMS", default: "lean")

    /// Referer sent with the top-level embed request: `none`, `app` (default),
    /// `youtube`, or any literal URL.
    nonisolated static let embedReferer: String = setting("SPECTO_EMBED_REFERER", default: "app")

    /// Bench runs are silent unless `SPECTO_PROTO_SILENT=0`.
    nonisolated static let isSilent: Bool = isExplicit && setting("SPECTO_PROTO_SILENT", default: "1") != "0"

    /// Seconds without ready media before an embed is abandoned for the watch page.
    nonisolated static let embedWatchdogSeconds: Double =
        Double(setting("SPECTO_EMBED_WATCHDOG", default: "12")) ?? 12

    /// Videos the embed player refused this session; they use the watch page.
    @MainActor static var refusedEmbedVideoIDs: Set<String> = []

    /// Generations whose embed document produced ready media.
    @MainActor static var readyGenerations: Set<UInt64> = []

    @MainActor static func usesEmbed(for videoId: String) -> Bool {
        self.mode == .embed && !self.refusedEmbedVideoIDs.contains(videoId)
    }

    nonisolated static func isEmbedURL(_ url: URL?) -> Bool {
        guard let url, url.host?.lowercased() == "www.youtube.com" else { return false }
        return url.path.hasPrefix("/embed/")
    }

    nonisolated static func embedURL(
        videoId: String,
        documentGeneration: UInt64,
        start: Double?
    ) -> URL? {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        guard !videoId.isEmpty,
              videoId.unicodeScalars.allSatisfy({ allowed.contains($0) })
        else { return nil }
        var components = URLComponents(string: "https://www.youtube.com/embed/\(videoId)")
        var items: [URLQueryItem] = [
            URLQueryItem(name: "autoplay", value: "1"),
            URLQueryItem(name: "enablejsapi", value: "1"),
            URLQueryItem(name: "playsinline", value: "1"),
        ]
        switch self.embedParams {
        case "min":
            break
        case "controls":
            items += [
                URLQueryItem(name: "rel", value: "0"),
                URLQueryItem(name: "iv_load_policy", value: "3"),
                URLQueryItem(name: "fs", value: "0"),
            ]
        default: // lean
            items += [
                URLQueryItem(name: "controls", value: "0"),
                URLQueryItem(name: "rel", value: "0"),
                URLQueryItem(name: "iv_load_policy", value: "3"),
                URLQueryItem(name: "disablekb", value: "1"),
                URLQueryItem(name: "fs", value: "0"),
            ]
        }
        if let start, start.isFinite, start >= 1 {
            items.append(URLQueryItem(name: "start", value: String(Int(start))))
        }
        // `v` is ignored by the embed player but lets the shared ad detection
        // (and anything else reading `?v=`) find the content video ID.
        items.append(URLQueryItem(name: "v", value: videoId))
        items.append(URLQueryItem(
            name: WebPlaybackDocumentGeneration.urlQueryKey,
            value: String(documentGeneration)
        ))
        components?.queryItems = items
        components?.fragment = "\(WebPlaybackDocumentGeneration.urlQueryKey)=\(documentGeneration)"
        return components?.url
    }

    nonisolated static var refererHeader: String? {
        switch self.embedReferer {
        case "none": nil
        case "app": "https://com.czubaker.specto/"
        case "youtube": "https://www.youtube.com/"
        default: self.embedReferer
        }
    }

    // MARK: Embed page script

    /// Runs on every watch-view document; acts only on `/embed/` pages, except
    /// for the timing probe, which also runs on watch pages when tracing.
    nonisolated static func embedPageScript(trace: Bool) -> String { // swiftlint:disable:this function_body_length
        """
        (function() {
            'use strict';
            const TRACE = \(trace ? "true" : "false");
            const SILENT = \(self.isSilent ? "true" : "false");
            const bridge = window.webkit.messageHandlers.youtubePlayer;
            if (SILENT) {
                // Bench runs make no sound: every path that sets Specto's
                // target volume now reads 0, and the document-start audio
                // guard keeps each media element muted at volume 0.
                try {
                    Object.defineProperty(window, '__spectoTargetVolume', {
                        configurable: false,
                        get: function() { return 0; },
                        set: function() {}
                    });
                } catch (e) {}
                if (typeof window.__spectoApplyTargetVolumeToAllMedia === 'function') {
                    window.__spectoApplyTargetVolumeToAllMedia();
                }
            }
            const isEmbed = location.pathname.indexOf('/embed/') === 0;
            function post(payload) {
                payload.documentGeneration = window.__spectoDocumentGeneration;
                try { bridge.postMessage(payload); } catch (e) {}
            }

            if (TRACE) {
                let sentFirstFrame = false;
                document.addEventListener('playing', function(event) {
                    const video = event.target;
                    if (sentFirstFrame || !video || video.tagName !== 'VIDEO') { return; }
                    sentFirstFrame = true;
                    const playingAt = performance.timeOrigin + performance.now();
                    const player = document.getElementById('movie_player');
                    const isAd = !!(player && player.classList
                        && player.classList.contains('ad-showing'));
                    function send(frameAt) {
                        post({
                            type: 'PROTO_TIMING',
                            page: isEmbed ? 'embed' : 'watch',
                            navigationStartEpoch: performance.timeOrigin,
                            playingEpoch: playingAt,
                            firstFrameEpoch: frameAt,
                            isAd: isAd
                        });
                    }
                    if (typeof video.requestVideoFrameCallback === 'function') {
                        video.requestVideoFrameCallback(function(now) {
                            send(performance.timeOrigin + now);
                        });
                    } else {
                        send(playingAt);
                    }
                }, true);
            }

            if (!isEmbed) { return; }

            // Embed-only: report refusals so Specto can fall back to the watch page.
            let reported = false;
            function textOf(node) {
                if (!node) { return ''; }
                if (typeof node === 'string') { return node; }
                if (node.simpleText) { return node.simpleText; }
                if (Array.isArray(node.runs)) {
                    return node.runs.map(function(run) { return run.text || ''; }).join('');
                }
                return '';
            }
            function report(payload) {
                if (reported) { return; }
                reported = true;
                payload.type = 'EMBED_ERROR';
                post(payload);
            }
            function player() { return document.getElementById('movie_player'); }
            function checkPlayability(source) {
                if (reported) { return true; }
                // The embed page's own verdict, in its inline config. A
                // refused embed (owner disabled embedding, age restriction,
                // unavailable recording) never reaches the player API.
                let preview = null;
                try {
                    const vars = window.ytcfg && typeof window.ytcfg.get === 'function'
                        ? window.ytcfg.get('PLAYER_VARS') : null;
                    const embedded = vars && vars.embedded_player_response
                        ? JSON.parse(vars.embedded_player_response) : null;
                    preview = embedded && embedded.previewPlayabilityStatus;
                } catch (e) {}
                if (preview && preview.status && preview.status !== 'OK') {
                    const screen = preview.errorScreen || {};
                    const interstitial = screen.playerInterstitialRenderer
                        && screen.playerInterstitialRenderer.content
                        && screen.playerInterstitialRenderer.content.interstitialViewModel;
                    const legacy = screen.playerErrorMessageRenderer;
                    report({
                        source: 'preview',
                        status: preview.status,
                        reason: preview.reason
                            || (interstitial && interstitial.description && interstitial.description.content)
                            || textOf(legacy && legacy.reason) || '',
                        subreason: (interstitial && interstitial.description && interstitial.description.content)
                            || textOf(legacy && legacy.subreason) || '',
                        playableInEmbed: preview.playableInEmbed === undefined ? null : !!preview.playableInEmbed,
                        code: null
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
                        status: status.status,
                        reason: status.reason || textOf(renderer && renderer.reason),
                        subreason: textOf(renderer && renderer.subreason),
                        playableInEmbed: status.playableInEmbed === undefined ? null : !!status.playableInEmbed,
                        code: null
                    });
                    return true;
                }
                const error = document.querySelector('.ytp-error');
                if (error && getComputedStyle(error).display !== 'none') {
                    report({
                        source: 'dom',
                        status: 'DOM_ERROR',
                        reason: (error.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 300),
                        code: null
                    });
                    return true;
                }
                return false;
            }
            function hookPlayer() {
                const p = player();
                if (!p || typeof p.addEventListener !== 'function') { return false; }
                if (p.__spectoEmbedHooked) { return true; }
                p.__spectoEmbedHooked = true;
                try {
                    p.addEventListener('onError', function(code) {
                        const number = Number(code && code.data !== undefined ? code.data : code);
                        // Read the playability text if there is one, then
                        // report the code either way.
                        if (!checkPlayability('onError')) {
                            report({ source: 'onError', status: 'PLAYER_ERROR', code: number, reason: '' });
                        }
                    });
                } catch (e) {}
                return true;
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
    }

    // MARK: Lite watch page

    static let liteWatchRuleListIdentifier = "specto-proto-lite-watch"

    /// WebKit's rule regexes have no `|`, so each alternative is its own rule.
    static let liteWatchRules: String = {
        let filters = [
            "^https?://i[0-9]*\\\\.ytimg\\\\.com/vi/",
            "^https?://i[0-9]*\\\\.ytimg\\\\.com/vi_webp/",
            "^https?://i[0-9]*\\\\.ytimg\\\\.com/an_webp/",
            "^https?://yt3\\\\.ggpht\\\\.com/",
            "^https?://yt3\\\\.googleusercontent\\\\.com/",
            "^https?://www\\\\.youtube\\\\.com/live_chat",
            "/youtubei/v1/guide",
            "/youtubei/v1/notification/",
            "^https?://fonts\\\\.gstatic\\\\.com/",
            "^https?://fonts\\\\.googleapis\\\\.com/",
        ]
        let rules = filters.map { "{\"trigger\": {\"url-filter\": \"\($0)\"}, \"action\": {\"type\": \"block\"}}" }
        return "[" + rules.joined(separator: ",\n") + "]"
    }()

    static let liteWatchStyleScript = """
    (function() {
        const style = document.createElement('style');
        style.id = 'specto-proto-lite';
        style.textContent = `
            ytd-watch-flexy #secondary, ytd-watch-flexy #below, ytd-watch-flexy #chat-container,
            ytd-comments, ytd-live-chat-frame, #masthead-container, tp-yt-app-drawer,
            ytd-mini-guide-renderer, ytd-guide-renderer, ytd-popup-container,
            #related, #panels, ytd-engagement-panel-section-list-renderer {
                display: none !important;
            }
        `;
        (document.head || document.documentElement).appendChild(style);
    })();
    """

    @MainActor static var liteRuleList: WKContentRuleList?

    /// Compiles the lite rules at launch, so the first watch page already has them.
    @MainActor static func prepareLiteWatchRules() {
        guard self.mode == .lite, self.liteRuleList == nil else { return }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: self.liteWatchRuleListIdentifier,
            encodedContentRuleList: self.liteWatchRules
        ) { list, error in
            Task { @MainActor in
                self.liteRuleList = list
                ProtoTrace.log("liteRulesCompiled", ["ok": list != nil, "error": String(describing: error)])
            }
        }
    }

    @MainActor static func installLiteWatchRules(on controller: WKUserContentController) {
        guard self.mode == .lite else { return }
        if let list = self.liteRuleList {
            controller.add(list)
            ProtoTrace.log("liteRules", ["ok": true, "precompiled": true])
            return
        }
        WKContentRuleListStore.default().compileContentRuleList(
            forIdentifier: self.liteWatchRuleListIdentifier,
            encodedContentRuleList: self.liteWatchRules
        ) { list, error in
            Task { @MainActor in
                if let list {
                    controller.add(list)
                    ProtoTrace.log("liteRules", ["ok": true])
                } else {
                    ProtoTrace.log("liteRules", ["ok": false, "error": String(describing: error)])
                }
            }
        }
    }

    // MARK: Fallback

    /// The embed player refused this document (or produced no media in time):
    /// load the watch page instead and remember the video for the session.
    @MainActor static func fallBackToWatchPage(generation: UInt64, reason: [String: Any]) {
        let watchWebView = YouTubeWatchWebView.shared
        guard self.mode == .embed,
              watchWebView.documentGeneration.accepts(generation: generation)
              || watchWebView.documentGeneration.inFlightGeneration == generation,
              let videoId = watchWebView.currentVideoId,
              self.isEmbedURL(watchWebView.webView?.url),
              !self.refusedEmbedVideoIDs.contains(videoId)
        else { return }
        self.refusedEmbedVideoIDs.insert(videoId)
        var fields = reason
        fields["videoId"] = videoId
        fields["generation"] = generation
        ProtoTrace.log("fallback", fields)
        watchWebView.reloadVideo(videoId: videoId, resumeAt: nil)
    }

    @MainActor static func startWatchdog(generation: UInt64, videoId: String) {
        guard self.mode == .embed else { return }
        let seconds = self.embedWatchdogSeconds
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(seconds))
            let watchWebView = YouTubeWatchWebView.shared
            guard watchWebView.currentVideoId == videoId,
                  watchWebView.documentGeneration.currentGeneration == generation,
                  !self.readyGenerations.contains(generation)
            else { return }
            self.fallBackToWatchPage(
                generation: generation,
                reason: ["source": "watchdog", "seconds": seconds]
            )
        }
    }
}

// MARK: - ProtoTrace

/// JSON-lines trace for the player experiment, in the container's tmp folder
/// (`specto-proto-trace.jsonl`). Only key events, never every state update.
@MainActor
enum ProtoTrace {
    static let isEnabled = YouTubePlayerPrototype.isExplicit
    private static var handle: FileHandle?
    private static var firsts: [UInt64: Set<String>] = [:]

    static var url: URL {
        URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("specto-proto-trace.jsonl")
    }

    static func log(_ event: String, _ fields: [String: Any] = [:]) {
        guard self.isEnabled else { return }
        var record = fields.compactMapValues { value -> Any? in
            JSONSerialization.isValidJSONObject([value]) ? value : String(describing: value)
        }
        record["event"] = event
        record["t"] = (Date().timeIntervalSince1970 * 1000).rounded()
        record["mode"] = YouTubePlayerPrototype.mode.rawValue
        guard let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]) else {
            return
        }
        if self.handle == nil {
            if !FileManager.default.fileExists(atPath: self.url.path) {
                FileManager.default.createFile(atPath: self.url.path, contents: nil)
            }
            self.handle = try? FileHandle(forWritingTo: self.url)
        }
        guard let handle = self.handle else { return }
        handle.seekToEndOfFile()
        handle.write(data)
        handle.write(Data([0x0A]))
        try? handle.synchronize()
    }

    /// Logs the first occurrence of `key` for a document generation.
    static func once(_ key: String, generation: UInt64, _ fields: [String: Any] = [:]) {
        guard self.isEnabled else { return }
        var seen = self.firsts[generation] ?? []
        guard !seen.contains(key) else { return }
        seen.insert(key)
        self.firsts[generation] = seen
        var record = fields
        record["generation"] = generation
        self.log(key, record)
    }

    /// Called for every STATE_UPDATE the watch bridge admits.
    static func observe(stateUpdate body: [String: Any], generation: UInt64) {
        let hasReadyMedia = body["hasReadyMedia"] as? Bool ?? false
        let isPlaying = body["isPlaying"] as? Bool ?? false
        let progress = body["progress"] as? Double ?? 0
        let isAd = body["isAd"] as? Bool ?? false
        if hasReadyMedia {
            YouTubePlayerPrototype.readyGenerations.insert(generation)
        }
        guard self.isEnabled else { return }
        let videoId = body["videoId"] as? String ?? ""
        if hasReadyMedia {
            self.once("firstReadyMedia", generation: generation, ["videoId": videoId, "isAd": isAd])
        }
        if isAd {
            self.once("adSeen", generation: generation, ["videoId": videoId])
        }
        if isPlaying, progress > 0.05, !isAd {
            self.once("firstContentProgress", generation: generation, [
                "videoId": videoId,
                "progress": progress,
                "duration": body["duration"] as? Double ?? 0,
                "isLive": body["isLive"] as? Bool ?? false,
            ])
        }
        if body["hasMediaError"] as? Bool == true {
            self.once("mediaError", generation: generation, ["videoId": videoId])
        }
    }
}

// MARK: - ProtoBench

/// Drives the player for measurement through distributed notifications named
/// `com.czubaker.specto.proto`, with the command as the notification object:
/// `play <id>`, `seek <s>`, `pause`, `resume`, `features`, `stats`, `stop`,
/// `mark <label>`. Results go to `ProtoTrace`.
@MainActor
enum ProtoBench {
    static let notificationName = Notification.Name("com.czubaker.specto.proto")
    private static var observer: NSObjectProtocol?

    static func installIfEnabled() {
        guard YouTubePlayerPrototype.isExplicit, self.observer == nil else { return }
        YouTubePlayerPrototype.prepareLiteWatchRules()
        self.observer = DistributedNotificationCenter.default().addObserver(
            forName: self.notificationName,
            object: nil,
            queue: .main
        ) { notification in
            let command = notification.object as? String ?? ""
            Task { @MainActor in ProtoBench.handle(command) }
        }
        ProtoTrace.log("benchReady", [
            "pid": ProcessInfo.processInfo.processIdentifier,
            "embedParams": YouTubePlayerPrototype.embedParams,
            "embedReferer": YouTubePlayerPrototype.embedReferer,
        ])
    }

    static func handle(_ command: String) {
        let parts = command.split(separator: " ", maxSplits: 1).map(String.init)
        guard let verb = parts.first else { return }
        let argument = parts.count > 1 ? parts[1] : ""
        let watchWebView = YouTubeWatchWebView.shared
        switch verb {
        case "play":
            guard let url = URL(string: "https://www.youtube.com/watch?v=\(argument)") else { return }
            ProtoTrace.log("benchPlay", ["videoId": argument])
            NotificationCenter.default.post(name: .spectoOpenURLs, object: [url])
        case "seek":
            guard let seconds = Double(argument) else { return }
            Task { await self.measureSeek(to: seconds) }
        case "pause":
            watchWebView.pause()
            ProtoTrace.log("benchPause")
        case "resume":
            watchWebView.play()
            ProtoTrace.log("benchResume")
        case "features":
            Task { await self.probeFeatures() }
        case "stats":
            Task { await self.pageStats(label: argument) }
        case "stop":
            watchWebView.coordinator?.playerService.stop()
            ProtoTrace.log("benchStop")
        case "quality":
            watchWebView.setQualityLevel(argument)
            ProtoTrace.log("benchQuality", ["level": argument])
        case "probe":
            Task {
                let state = await self.evaluateJSON(self.probeScript)
                ProtoTrace.log("probe", [
                    "state": state ?? NSNull(),
                    "videoId": watchWebView.currentVideoId ?? "",
                    "url": watchWebView.webView?.url?.path ?? "",
                ])
            }
        case "mark":
            ProtoTrace.log("mark", ["label": argument])
        default:
            ProtoTrace.log("benchUnknown", ["command": command])
        }
    }

    private static func evaluateJSON(_ script: String) async -> Any? {
        guard let webView = YouTubeWatchWebView.shared.webView else { return nil }
        let text: String? = await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
        guard let text, let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    nonisolated private static func quoted(_ error: Error) -> String {
        let data = try? JSONEncoder().encode(String(describing: error))
        return data.flatMap { String(data: $0, encoding: .utf8) } ?? "\"error\""
    }

    private static func callAsyncJSON(_ body: String) async -> Any? {
        guard let webView = YouTubeWatchWebView.shared.webView else { return nil }
        let text: String? = await withCheckedContinuation { continuation in
            webView.callAsyncJavaScript(body, arguments: [:], in: nil, in: .page) { result in
                switch result {
                case let .success(value): continuation.resume(returning: value as? String)
                case let .failure(error): continuation.resume(returning: "{\"jsError\":\(Self.quoted(error))}")
                }
            }
        }
        guard let text, let data = text.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    /// Seek latency in the page: assignment → `seeked` → next presented frame.
    static func measureSeek(to seconds: Double) async {
        let script = """
        const video = document.querySelector('#movie_player video') || document.querySelector('video');
        if (!video) { return JSON.stringify({ error: 'no-video' }); }
        const t0 = performance.now();
        const from = video.currentTime;
        const result = await new Promise(function(resolve) {
            let seekedAt = null;
            const timeout = setTimeout(function() {
                resolve({ timeout: true, seekedMs: seekedAt === null ? null : seekedAt - t0 });
            }, 15000);
            video.addEventListener('seeked', function onSeeked() {
                video.removeEventListener('seeked', onSeeked);
                seekedAt = performance.now();
                if (typeof video.requestVideoFrameCallback === 'function' && !video.paused) {
                    video.requestVideoFrameCallback(function(now) {
                        clearTimeout(timeout);
                        resolve({ seekedMs: seekedAt - t0, frameMs: now - t0 });
                    });
                } else {
                    clearTimeout(timeout);
                    resolve({ seekedMs: seekedAt - t0, frameMs: null });
                }
            });
            const offset = typeof window.__spectoLiveWindowStart === 'number' ? window.__spectoLiveWindowStart : 0;
            video.currentTime = offset + \(seconds);
        });
        result.from = from;
        result.to = video.currentTime;
        result.readyState = video.readyState;
        return JSON.stringify(result);
        """
        let result = await self.callAsyncJSON(script)
        ProtoTrace.log("seek", [
            "target": seconds,
            "result": result ?? NSNull(),
            "videoId": YouTubeWatchWebView.shared.currentVideoId ?? "",
        ])
    }

    static let pageStatsScript = """
    (function() {
        try {
            const resources = performance.getEntriesByType('resource');
            const nav = performance.getEntriesByType('navigation')[0];
            const video = document.querySelector('#movie_player video') || document.querySelector('video');
            const player = document.getElementById('movie_player');
            let quality = null;
            try { quality = video && video.getVideoPlaybackQuality ? video.getVideoPlaybackQuality() : null; } catch (e) {}
            const byType = {};
            resources.forEach(function(entry) {
                const type = entry.initiatorType || 'other';
                byType[type] = (byType[type] || 0) + 1;
            });
            const hosts = {};
            resources.forEach(function(entry) {
                try {
                    const host = new URL(entry.name).host;
                    hosts[host] = (hosts[host] || 0) + 1;
                } catch (e) {}
            });
            return JSON.stringify({
                path: location.pathname,
                elements: document.getElementsByTagName('*').length,
                scripts: document.scripts.length,
                iframes: document.querySelectorAll('iframe').length,
                resources: resources.length,
                resourceTransfer: resources.reduce(function(sum, e) { return sum + (e.transferSize || 0); }, 0),
                resourceDecoded: resources.reduce(function(sum, e) { return sum + (e.decodedBodySize || 0); }, 0),
                byType: byType,
                hosts: hosts,
                nav: nav ? {
                    ttfb: nav.responseStart, dcl: nav.domContentLoadedEventEnd,
                    load: nav.loadEventEnd, transfer: nav.transferSize, decoded: nav.decodedBodySize
                } : null,
                video: video ? {
                    width: video.videoWidth, height: video.videoHeight,
                    currentTime: video.currentTime, paused: video.paused,
                    volume: video.volume, muted: video.muted,
                    frames: quality ? quality.totalVideoFrames : null,
                    dropped: quality ? quality.droppedVideoFrames : null
                } : null,
                playbackQuality: player && player.getPlaybackQuality ? player.getPlaybackQuality() : null,
                adShowing: !!(player && player.classList && player.classList.contains('ad-showing')),
                hasPlayerResponse: !!(player && typeof player.getPlayerResponse === 'function'
                    && player.getPlayerResponse()),
                endscreen: !!document.querySelector('.ytp-endscreen-content, .ytp-pause-overlay'),
                errorText: (function() {
                    const error = document.querySelector('.ytp-error');
                    return error ? (error.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 200) : null;
                })()
            });
        } catch (e) { return JSON.stringify({ error: String(e) }); }
    })();
    """

    static let probeScript = """
    (function() {
        try {
            const player = document.getElementById('movie_player');
            let response = null;
            try { response = player && player.getPlayerResponse ? player.getPlayerResponse() : null; } catch (e) {}
            let embedded = null;
            try {
                const vars = window.ytcfg && window.ytcfg.get ? window.ytcfg.get('PLAYER_VARS') : null;
                embedded = vars && vars.embedded_player_response ? JSON.parse(vars.embedded_player_response) : null;
            } catch (e) {}
            function text(selector) {
                const node = document.querySelector(selector);
                return node ? (node.textContent || '').replace(/\\s+/g, ' ').trim().slice(0, 300) : null;
            }
            return JSON.stringify({
                playerState: player && player.getPlayerState ? player.getPlayerState() : null,
                playability: response && response.playabilityStatus ? {
                    status: response.playabilityStatus.status,
                    reason: response.playabilityStatus.reason,
                    playableInEmbed: response.playabilityStatus.playableInEmbed
                } : null,
                preview: embedded && embedded.previewPlayabilityStatus ? embedded.previewPlayabilityStatus : null,
                embeddedKeys: embedded ? Object.keys(embedded) : null,
                error: text('.ytp-error'),
                offline: text('.ytp-offline-slate'),
                playerClasses: player ? player.className : null,
                video: (function() {
                    const v = document.querySelector('video');
                    return v ? { readyState: v.readyState, src: !!v.currentSrc, t: v.currentTime, paused: v.paused,
                                 error: v.error ? v.error.code : null } : null;
                })(),
                bodyText: (document.body ? document.body.textContent : '').replace(/\\s+/g, ' ').trim().slice(0, 400)
            });
        } catch (e) { return JSON.stringify({ error: String(e) }); }
    })();
    """

    static func pageStats(label: String) async {
        let stats = await self.evaluateJSON(self.pageStatsScript)
        ProtoTrace.log("stats", [
            "label": label,
            "stats": stats ?? NSNull(),
            "videoId": YouTubeWatchWebView.shared.currentVideoId ?? "",
            "url": YouTubeWatchWebView.shared.webView?.url?.path ?? "",
        ])
    }

    /// Exercises the controls Specto's native UI uses, through the same
    /// `YouTubeWatchWebView` methods, and records whether each took effect.
    static func probeFeatures() async {
        let watchWebView = YouTubeWatchWebView.shared
        var result: [String: Any] = [
            "videoId": watchWebView.currentVideoId ?? "",
            "path": watchWebView.webView?.url?.path ?? "",
        ]

        let qualities = await watchWebView.availableQualityLevels()
        result["qualities"] = qualities
        result["qualityBefore"] = await watchWebView.currentQualityLevel() ?? NSNull()
        if let target = qualities.first(where: { $0 != "auto" && $0 != "tiny" }) {
            watchWebView.setQualityLevel(target)
            try? await Task.sleep(for: .milliseconds(2500))
            result["qualityRequested"] = target
            result["qualityAfter"] = await watchWebView.currentQualityLevel() ?? NSNull()
            watchWebView.setQualityLevel("auto")
        }

        let captions = await watchWebView.availableCaptionTracks()
        result["captions"] = captions.map(\.languageCode)
        if let first = captions.first {
            watchWebView.setCaptionTrack(languageCode: first.languageCode)
            try? await Task.sleep(for: .milliseconds(1500))
            result["captionRequested"] = first.languageCode
            result["captionAfter"] = await watchWebView.currentCaptionLanguageCode() ?? NSNull()
            let rendered = await self.evaluateJSON("""
            JSON.stringify(document.querySelectorAll('.ytp-caption-window-container .caption-window').length)
            """)
            result["captionWindows"] = rendered ?? NSNull()
            watchWebView.setCaptionTrack(languageCode: nil)
        }

        result["audioTracks"] = await watchWebView.availableAudioTracks().map(\.id)
        result["audioTrack"] = await watchWebView.currentAudioTrackID() ?? NSNull()

        let rates = await watchWebView.availablePlaybackRates()
        result["rates"] = rates
        watchWebView.setPlaybackRate(1.5)
        try? await Task.sleep(for: .milliseconds(600))
        result["rateAfter"] = await watchWebView.currentPlaybackRate() ?? NSNull()
        watchWebView.setPlaybackRate(1)

        let volumeScript = """
        JSON.stringify((function() {
            const v = document.querySelector('#movie_player video') || document.querySelector('video');
            return v ? { volume: v.volume, muted: v.muted, paused: v.paused } : null;
        })())
        """
        let originalVolume = watchWebView.coordinator?.playerService.volume ?? 1
        watchWebView.setVolume(0.37)
        try? await Task.sleep(for: .milliseconds(400))
        result["volumeAfter"] = await self.evaluateJSON(volumeScript) ?? NSNull()
        watchWebView.setVolume(originalVolume)

        watchWebView.pause()
        try? await Task.sleep(for: .milliseconds(600))
        result["afterPause"] = await self.evaluateJSON(volumeScript) ?? NSNull()
        watchWebView.play()
        try? await Task.sleep(for: .milliseconds(800))
        result["afterPlay"] = await self.evaluateJSON(volumeScript) ?? NSNull()

        result["storyboard"] = await watchWebView.storyboardSpec(
            expectedVideoId: watchWebView.currentVideoId
        ) != nil
        ProtoTrace.log("features", result)
    }
}
