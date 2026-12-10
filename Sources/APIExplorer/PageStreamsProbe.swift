import AppKit
import Foundation
import WebKit

// MARK: - PageStreamsProbe

// `page-streams <videoId> [seconds]`: loads the watch page in a WKWebView, as Specto's watch view
// does (Safari's user agent, signed out, `SOCS=CAI`, a data store that keeps nothing), lets the
// page's own player start, and reports what it plays:
//
// - whether the `<video>` is fed through Media Source (a `blob:` URL) or a native HLS `src`;
// - which client the page presents (`INNERTUBE_CLIENT_NAME`/`VERSION`);
// - whether the page's player response lists `hlsManifestUrl`;
// - which query keys the page's requests to googlevideo.com carry, in particular `pot` (the
//   attestation token BotGuard mints in the page) and `sabr`;
// - then, for the hybrid route, whether the page's own HLS manifest serves its segments to a
//   player outside the page: as it is, and with the page's own token appended the way open-source
//   clients attach one (`…/pot/<token>`).
//
// Values (URLs, tokens, visitor IDs) never leave the process: only statuses, key names, counts and
// sizes are printed. The page is muted: nothing makes a sound.

@MainActor
final class PageStreamsProbe: NSObject, WKNavigationDelegate {
    private let webView: WKWebView
    private let window: NSWindow
    private(set) var didFinish = false

    /// Hooks installed before the page's own scripts run: requests, media sources and `src`s.
    static let hookScript = #"""
    (() => {
      const P = window.__spectoProbe = { requests: [], srcs: [], objectURLs: [], pot: null, playerPot: false, playerRequests: 0, sabrPot: null, sabrShape: null };
      // A SABR request body is a protocol buffer; the page's attestation token travels in it
      // (as open-source clients document it: field 19, the streamer context, then its field 2).
      function varint(b, i) { let r = 0, s = 0, x; do { x = b[i++]; r += (x & 0x7f) * Math.pow(2, s); s += 7; } while ((x & 0x80) && i < b.length); return [r, i]; }
      function fields(b) {
        const out = []; let i = 0;
        while (i < b.length) {
          let key; [key, i] = varint(b, i); const f = Math.floor(key / 8), w = key & 7;
          if (w === 0) { [, i] = varint(b, i); out.push({ f, w }); }
          else if (w === 2) { let len; [len, i] = varint(b, i); out.push({ f, w, start: i, len }); i += len; }
          else if (w === 1) { i += 8; out.push({ f, w }); }
          else if (w === 5) { i += 4; out.push({ f, w }); }
          else break;
        }
        return out;
      }
      function sabrToken(body) {
        try {
          const bytes = body instanceof ArrayBuffer ? new Uint8Array(body) : (ArrayBuffer.isView(body) ? new Uint8Array(body.buffer, body.byteOffset, body.byteLength) : null);
          if (!bytes) return;
          const top = fields(bytes);
          const context = top.find(x => x.f === 19 && x.w === 2);
          if (!context) { P.sabrShape = P.sabrShape || 'top ' + top.map(x => x.f).join(','); return; }
          const inner = fields(bytes.subarray(context.start, context.start + context.len));
          P.sabrShape = 'top ' + top.map(x => x.f).join(',') + '; context ' + inner.map(x => x.f + (x.len !== undefined ? ':' + x.len : '')).join(',');
          const token = inner.find(x => x.f === 2 && x.w === 2);
          P.tokenLengths = (P.tokenLengths || []).concat([token ? token.len : 0]).slice(-12);
          // Keep the longest: the player starts on a short placeholder until BotGuard has run.
          if (!token || (P.sabrPotBytes || 0) >= token.len) return;
          P.sabrPotBytes = token.len;
          const raw = bytes.subarray(context.start + token.start, context.start + token.start + token.len);
          let text = ''; for (const c of raw) text += String.fromCharCode(c);
          P.sabrPot = btoa(text).replace(/\+/g, '-').replace(/\//g, '_');
        } catch (e) {}
      }
      function note(url, method, body) {
        try {
          const u = new URL(url, location.href);
          if (u.pathname.includes('/youtubei/v1/player')) {
            P.playerRequests++;
            if (typeof body === 'string' && body.includes('"poToken"')) P.playerPot = true;
            return;
          }
          if (!u.hostname.endsWith('googlevideo.com')) return;
          const pot = u.searchParams.get('pot');
          if (pot && !P.pot) P.pot = pot;
          if (u.searchParams.has('sabr')) {
            P.sabrBodyTypes = (P.sabrBodyTypes || []).concat([Object.prototype.toString.call(body)]).slice(-4);
            if (body instanceof Blob) body.arrayBuffer().then(sabrToken);
            else if (body) sabrToken(body);
          }
          let size = 0;
          if (body && body.byteLength !== undefined) size = body.byteLength;
          else if (typeof body === 'string') size = body.length;
          if (P.requests.length < 400) P.requests.push({ host: u.hostname.startsWith('manifest') ? 'manifest' : 'rr', path: u.pathname.split('/').slice(0, 3).join('/'), keys: [...u.searchParams.keys()].sort().join(','), method: method || 'GET', size });
        } catch (e) {}
      }
      const originalFetch = window.fetch;
      window.fetch = function (input, init) {
        const url = typeof input === 'string' ? input : (input && input.url) || String(input);
        let body = init && init.body;
        if (!body && input instanceof Request && input.method === 'POST' && url.includes('sabr=')) {
          try { input.clone().arrayBuffer().then(sabrToken); } catch (e) {}
          body = 'Request';
        }
        note(url, (init && init.method) || (input && input.method), body);
        return originalFetch.apply(this, arguments);
      };
      const originalOpen = XMLHttpRequest.prototype.open;
      const originalSend = XMLHttpRequest.prototype.send;
      XMLHttpRequest.prototype.open = function (method, url) { this.__probe = [method, url]; return originalOpen.apply(this, arguments); };
      XMLHttpRequest.prototype.send = function (body) { if (this.__probe) note(this.__probe[1], this.__probe[0], body); return originalSend.apply(this, arguments); };
      const srcDescriptor = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'src');
      Object.defineProperty(HTMLMediaElement.prototype, 'src', {
        configurable: true,
        get() { return srcDescriptor.get.call(this); },
        set(value) { P.srcs.push(String(value).split(':')[0]); srcDescriptor.set.call(this, value); }
      });
      const originalCreate = URL.createObjectURL;
      URL.createObjectURL = function (object) {
        const kind = (window.ManagedMediaSource && object instanceof window.ManagedMediaSource) ? 'ManagedMediaSource'
          : (window.MediaSource && object instanceof window.MediaSource) ? 'MediaSource'
          : (object && object.constructor && object.constructor.name) || typeof object;
        P.objectURLs.push(kind);
        return originalCreate.apply(this, arguments);
      };
      // Muted from the start, and again whenever the player unmutes it.
      document.addEventListener('play', (event) => { if (event.target && event.target.muted === false) event.target.muted = true; }, true);
      document.addEventListener('volumechange', (event) => { if (event.target && event.target.muted === false) event.target.muted = true; }, true);
    })();
    """#

    /// What the page knows once its player runs. The manifest URL and token are returned to the
    /// probe (not printed) so it can test them.
    static let readScript = #"""
    (() => {
      const P = window.__spectoProbe || {};
      const video = document.querySelector('video');
      const player = document.getElementById('movie_player');
      let response = null;
      try { response = player && player.getPlayerResponse ? player.getPlayerResponse() : null; } catch (e) {}
      if (!response && window.ytInitialPlayerResponse) response = window.ytInitialPlayerResponse;
      const streaming = (response && response.streamingData) || {};
      const cfg = window.ytcfg && window.ytcfg.get ? window.ytcfg : null;
      let stats = null;
      try { stats = player && player.getVideoStats ? player.getVideoStats() : null; } catch (e) {}
      const groups = {};
      for (const r of (P.requests || [])) { const k = r.host + ' ' + r.method + ' ' + r.path + ' [' + r.keys + ']'; groups[k] = (groups[k] || 0) + 1; }
      return JSON.stringify({
        clientName: cfg ? String(cfg.get('INNERTUBE_CLIENT_NAME')) : null,
        clientVersion: cfg ? String(cfg.get('INNERTUBE_CLIENT_VERSION')) : null,
        videoSrcScheme: video ? String(video.currentSrc || video.src || '').split(':')[0] : null,
        readyState: video ? video.readyState : null,
        currentTime: video ? video.currentTime : null,
        paused: video ? video.paused : null,
        muted: video ? video.muted : null,
        srcAssignments: P.srcs || [],
        objectURLs: P.objectURLs || [],
        hasManagedMediaSource: !!window.ManagedMediaSource,
        hasMediaSource: !!window.MediaSource,
        playability: response && response.playabilityStatus ? response.playabilityStatus.status : null,
        streamingKeys: Object.keys(streaming).sort(),
        hlsManifestUrl: streaming.hlsManifestUrl || null,
        adaptiveCount: (streaming.adaptiveFormats || []).length,
        adaptivePlain: (streaming.adaptiveFormats || []).filter(f => f.url).length,
        adaptiveCiphered: (streaming.adaptiveFormats || []).filter(f => f.signatureCipher).length,
        playerRequests: P.playerRequests || 0,
        playerRequestHadPoToken: !!P.playerPot,
        pageToken: P.pot || P.sabrPot || null,
        tokenSource: P.pot ? 'url' : (P.sabrPot ? 'sabr body' : null),
        tokenLength: (P.pot || P.sabrPot || '').length,
        sabrShape: P.sabrShape,
        sabrBodyTypes: P.sabrBodyTypes || [],
        tokenLengths: P.tokenLengths || [],
        visitorData: cfg ? (cfg.get('VISITOR_DATA') || null) : null,
        requestGroups: groups,
        statsKeys: stats ? Object.keys(stats).sort() : [],
        isAd: !!(player && player.classList && player.classList.contains('ad-showing'))
      });
    })()
    """#

    init(userAgent: String) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.hookScript, injectionTime: .atDocumentStart, forMainFrameOnly: true, in: .page)
        )
        self.webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 960, height: 540), configuration: configuration)
        self.webView.customUserAgent = userAgent
        // Off screen, but in a window, so the page lays out and its player starts as it would.
        self.window = NSWindow(
            contentRect: NSRect(x: -4000, y: -4000, width: 960, height: 540),
            styleMask: [.borderless], backing: .buffered, defer: false
        )
        super.init()
        self.window.contentView = self.webView
        self.window.orderBack(nil)
        self.webView.navigationDelegate = self
    }

    func load(videoId: String) async {
        if let consent = HTTPCookie(properties: [
            .domain: ".youtube.com", .path: "/", .name: "SOCS", .value: "CAI", .secure: true,
        ]) {
            await self.webView.configuration.websiteDataStore.httpCookieStore.setCookie(consent)
        }
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(videoId)&hl=en") else { return }
        self.webView.load(URLRequest(url: url))
    }

    func read() async -> [String: Any]? {
        guard let string = try? await self.webView.evaluateJavaScript(Self.readScript) as? String else { return nil }
        return try? JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any]
    }

    func seekToMiddle() async {
        _ = try? await self.webView.evaluateJavaScript(
            "(() => { const p = document.getElementById('movie_player'); if (p && p.getDuration) p.seekTo(p.getDuration() * 0.6, true); return 1; })()"
        )
    }

    func tearDown() {
        self.webView.stopLoading()
        self.webView.loadHTMLString("", baseURL: nil)
        self.window.orderOut(nil)
    }

    nonisolated func webView(_: WKWebView, didFinish _: WKNavigation!) {
        MainActor.assumeIsolated {
            self.didFinish = true
        }
    }
}

/// Runs the page probe on the main thread, which WebKit needs a run loop on; the explorer's other
/// commands run on a detached task while the main thread waits.
@MainActor
func runPageStreamsProbe(arguments: [String]) {
    guard let videoId = arguments.first else {
        print("❌ Usage: page-streams <videoId> [seconds]")
        return
    }
    let seconds = arguments.dropFirst().first.flatMap(Double.init) ?? 15
    _ = NSApplication.shared
    NSApplication.shared.setActivationPolicy(.prohibited)
    let probe = PageStreamsProbe(userAgent: NativeStreamRoute.safariUserAgent)
    var done = false
    var page: [String: Any]?
    Task { @MainActor in
        print("🌐 Watch page \(videoId) in a WKWebView (Safari user agent, signed out), \(Int(seconds)) s")
        await probe.load(videoId: videoId)
        // Halfway, a seek makes the player ask for new media, with whatever token it has by then.
        try? await Task.sleep(for: .seconds(seconds / 2))
        await probe.seekToMiddle()
        try? await Task.sleep(for: .seconds(seconds / 2))
        page = await probe.read()
        done = true
    }
    while !done {
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }
    guard let page else {
        print("❌ The page could not be read")
        probe.tearDown()
        return
    }
    let shown = [
        "clientName", "clientVersion", "playability", "videoSrcScheme", "readyState", "currentTime", "paused", "muted",
        "srcAssignments", "objectURLs", "hasManagedMediaSource", "hasMediaSource", "streamingKeys",
        "adaptiveCount", "adaptivePlain", "adaptiveCiphered", "playerRequests", "playerRequestHadPoToken", "isAd",
        "tokenSource", "tokenLength", "sabrShape", "sabrBodyTypes", "tokenLengths",
    ]
    for key in shown {
        print("   \(key): \(page[key].map { "\($0)" }?.replacingOccurrences(of: "\n", with: " ") ?? "nil")")
    }
    print("   hlsManifestUrl: \(page["hlsManifestUrl"] is String ? "present" : "missing")")
    print("   page token seen in its googlevideo requests: \(page["pageToken"] is String ? "yes" : "no")")
    print("   page visitor data: \(page["visitorData"] is String ? "present" : "missing")")
    print("   googlevideo requests by kind (count):")
    for (key, count) in ((page["requestGroups"] as? [String: Int]) ?? [:]).sorted(by: { $0.value > $1.value }).prefix(12) {
        print("     \(count)× \(key)")
    }

    // The hybrid route: the page's own manifest, played by a player outside the page.
    if let manifest = page["hlsManifestUrl"] as? String {
        var hybridDone = false
        Task { @MainActor in
            let prober = NativeStreamProber()
            var variants: [(String, URL)] = []
            if let plain = URL(string: manifest) {
                variants.append(("as it is", plain))
            }
            if let token = page["pageToken"] as? String,
               let withToken = URL(string: manifest.hasSuffix("/") ? "\(manifest)pot/\(token)" : "\(manifest)/pot/\(token)")
            {
                variants.append(("with the page's pot", withToken))
            }
            for (label, url) in variants {
                var result = NativeStreamResult()
                result.hasHLS = true
                await prober.checkManifest(url, isLive: false, into: &result)
                print("   hybrid, manifest \(label): master \(result.hlsMaster), \(result.hlsVariants) variants (top \(result.hlsTopHeight)p),"
                    + " \(result.hlsSegments) segments; first segment \(result.hlsStartSegment), at 90% \(result.hlsEndSegment)"
                    + " (\(result.hlsEndSegmentKBps) KB/s)")
            }
            hybridDone = true
        }
        while !hybridDone {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    // The page's token on the native clients' streams: their files stop after the first minute
    // without one. The player request carries the page's own visitor data, which the token is
    // bound to.
    if let token = page["pageToken"] as? String {
        var tokenDone = false
        let visitorData = page["visitorData"] as? String
        let testVideos = arguments.dropFirst(2).isEmpty ? [videoId] : Array(arguments.dropFirst(2))
        Task { @MainActor in
            let prober = NativeStreamProber()
            await prober.prepare()
            if let visitorData {
                prober.useVisitorData(visitorData)
            }
            for testVideo in testVideos {
                for route in NativeStreamRoute.all(webVersion: prober.webVersion) where ["ios", "android_vr"].contains(route.name) {
                    let lines = await prober.tokenCheck(videoId: testVideo, route: route, token: token)
                    print("   \(testVideo) \(route.name) with the page's token: \(lines)")
                }
            }
            tokenDone = true
        }
        while !tokenDone {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
    }
    probe.tearDown()
}
