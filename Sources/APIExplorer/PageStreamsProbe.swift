import AppKit
import Foundation
import WebKit

// MARK: - PageStreamsProbeOptions

/// How `page-streams` varies its run.
struct PageStreamsProbeOptions {
    /// Tells the page that only H.264 and AAC can be decoded, so its player picks the formats
    /// `AVPlayer` opens from a file.
    var onlyAVC = false
    /// How long the player is driven forward, in seconds of the clock.
    var seconds = 20
    /// The quality the player is asked for (`hd1080`, `hd720`, `large`, …), when given.
    var quality: String?
}

/// `page-streams <videoId>`: loads the video's watch page in a web view, signed out, the way the
/// app's web player does, and reports what YouTube's own player on that page is given and what it
/// hands to the system's decoder through Media Source Extensions.
///
/// It answers what a download can be made of (ADR-0086): whether the page's `player` answer
/// carries an HLS manifest and whether that manifest's segments serve to their end, and how much
/// of the video the page's player appends when it is led forward. Stream URLs carry the caller's
/// IP address, so none is printed. The sound is muted.
@MainActor
func explorePageStreams(videoId: String, options: PageStreamsProbeOptions) async {
    print("📡 Page streams for \(videoId) (watch page in a web view, signed out\(options.onlyAVC ? ", H.264 and AAC only" : ""))")
    guard let pageURL = URL(string: "https://www.youtube.com/watch?v=\(videoId)") else {
        print("❌ Bad video ID")
        return
    }

    NSApplication.shared.setActivationPolicy(.accessory)

    let configuration = WKWebViewConfiguration()
    let store = WKWebsiteDataStore.nonPersistent()
    // The answer "Reject all" to YouTube's cookie question, as the app's signed-out player
    // carries it (`PlaybackConsentCookie`).
    if let consent = HTTPCookie(properties: [
        .name: "SOCS", .value: "CAE=", .domain: ".youtube.com", .path: "/", .secure: "TRUE",
        .expires: Date().addingTimeInterval(86400),
    ]) {
        await store.httpCookieStore.setCookie(consent)
    }
    configuration.websiteDataStore = store
    configuration.mediaTypesRequiringUserActionForPlayback = []
    let hook = PageStreamsProbeScript.hook.replacingOccurrences(of: "__ONLY_AVC__", with: options.onlyAVC ? "true" : "false")
    configuration.userContentController.addUserScript(
        WKUserScript(source: hook, injectionTime: .atDocumentStart, forMainFrameOnly: true)
    )

    let frame = NSRect(x: 0, y: 0, width: 1280, height: 720)
    let webView = WKWebView(frame: frame, configuration: configuration)
    // Kept in step with `WebKitManager.userAgent` in the app.
    webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    // A web view outside a window never starts its video.
    let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = webView
    window.alphaValue = 0.01
    window.ignoresMouseEvents = true
    window.orderBack(nil)
    webView.load(URLRequest(url: pageURL))

    func state() async -> [String: Any] {
        guard let text = try? await webView.callAsyncJavaScript(PageStreamsProbeScript.state, contentWorld: .page) as? String,
              let json = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any]
        else { return [:] }
        return json
    }

    // The page and its player.
    var current: [String: Any] = [:]
    for _ in 0 ..< 60 {
        try? await Task.sleep(for: .milliseconds(500))
        current = await state()
        if current["ready"] as? Bool == true, current["status"] != nil {
            break
        }
    }
    guard current["ready"] as? Bool == true else {
        print("   ❌ The page's player never appeared (title: \(current["title"] as? String ?? "?"))")
        return
    }
    print("   client: \(current["client"] as? String ?? "?") \(current["clientVersion"] as? String ?? "?"), page \(current["visibility"] as? String ?? "?")")
    print("   playabilityStatus.status: \(current["status"] as? String ?? "missing")"
        + ((current["reason"] as? String).map { ", reason: \($0)" } ?? ""))
    print("   videoDetails.lengthSeconds: \(current["length"] as? String ?? "?")")
    print("   streamingData keys: \((current["streamingKeys"] as? [String] ?? []).joined(separator: ", "))")
    print("   adaptiveFormats: \(current["adaptive"] as? Int ?? 0), \(current["withURL"] as? Int ?? 0) with a plain url,"
        + " \(current["ciphered"] as? Int ?? 0) ciphered")
    print("   media source classes in the page: \((current["sourceClasses"] as? [String] ?? []).joined(separator: ", "))")

    if let manifest = current["hls"] as? String, let manifestURL = URL(string: manifest) {
        print("   hlsManifestUrl: present, host \(manifestURL.host ?? "?")")
        await probeManifest(manifestURL, userAgent: webView.customUserAgent ?? "")
    } else {
        print("   hlsManifestUrl: missing")
    }

    // What the player does by itself.
    for second in 1 ... 8 {
        try? await Task.sleep(for: .seconds(1))
        current = await state()
        if second == 4 || second == 8 {
            print("   after \(second) s by itself: \(PageStreamsProbeScript.summary(of: current))")
        }
    }
    if let quality = options.quality {
        _ = try? await webView.callAsyncJavaScript(
            "const p = document.getElementById('movie_player');"
                + " if (p && p.setPlaybackQualityRange) { p.setPlaybackQualityRange(q, q); } return true;",
            arguments: ["q": quality],
            contentWorld: .page
        )
        print("   asked the player for \(quality)")
    }

    // Led forward: the playhead is put at the end of what is buffered, again and again.
    let before = current
    let started = Date()
    while Date().timeIntervalSince(started) < Double(options.seconds) {
        _ = try? await webView.callAsyncJavaScript(PageStreamsProbeScript.hop, contentWorld: .page)
        try? await Task.sleep(for: .milliseconds(250))
    }
    current = await state()
    let elapsed = Date().timeIntervalSince(started)
    print("   after \(Int(elapsed)) s led forward: \(PageStreamsProbeScript.summary(of: current))")
    let covered = (current["covered"] as? Double ?? 0) - (before["covered"] as? Double ?? 0)
    let bytes = (current["bytes"] as? Double ?? 0) - (before["bytes"] as? Double ?? 0)
    print(String(
        format: "   led forward: %.0f s of video and %.1f MB in %.0f s, %.1f times the video's own pace",
        covered, bytes / 1_000_000, elapsed, covered / max(elapsed, 1)
    ))
    for buffer in current["buffers"] as? [[String: Any]] ?? [] {
        print("     • \(buffer["type"] as? String ?? "?"): \(buffer["appends"] as? Int ?? 0) appends,"
            + " \((buffer["bytes"] as? Int ?? 0) / 1000) kB, \(buffer["aborts"] as? Int ?? 0) aborts,"
            + " first boxes \((buffer["boxes"] as? [String] ?? []).prefix(14).joined(separator: " "))")
    }
    window.orderOut(nil)
}

/// Reads a master playlist and asks for the start, the middle and the end of one of its streams.
private func probeManifest(_ manifestURL: URL, userAgent: String) async {
    let session = URLSession(configuration: .ephemeral)
    func fetch(_ url: URL, range: String? = nil) async -> (Data, Int) {
        var request = URLRequest(url: url)
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        if let range {
            request.setValue(range, forHTTPHeaderField: "Range")
        }
        guard let (data, response) = try? await session.data(for: request) else { return (Data(), 0) }
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    let (master, masterStatus) = await fetch(manifestURL)
    let lines = String(decoding: master, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    let variants = lines.enumerated().filter { $0.element.hasPrefix("#EXT-X-STREAM-INF:") }
    let audio = lines.filter { $0.hasPrefix("#EXT-X-MEDIA:") && $0.contains("TYPE=AUDIO") }
    print("     master playlist: HTTP \(masterStatus), \(variants.count) variants, \(audio.count) audio renditions")
    var kinds = Set<String>()
    for (_, line) in variants {
        let resolution = line.range(of: #"RESOLUTION=\d+x\d+"#, options: .regularExpression).map { String(line[$0]) } ?? "?"
        let codecs = line.range(of: #"CODECS="[^"]*""#, options: .regularExpression).map { String(line[$0]) } ?? "?"
        kinds.insert("\(resolution) \(codecs)")
    }
    print("     variants: \(kinds.sorted().joined(separator: " | "))")

    // The last variant is the largest picture in YouTube's manifests.
    guard let (index, _) = variants.last, index + 1 < lines.count, let playlistURL = URL(string: lines[index + 1]) else { return }
    let (playlist, playlistStatus) = await fetch(playlistURL)
    let playlistLines = String(decoding: playlist, as: UTF8.self).split(whereSeparator: \.isNewline).map(String.init)
    let segments = playlistLines.filter { !$0.hasPrefix("#") && !$0.isEmpty }
    let length = playlistLines
        .filter { $0.hasPrefix("#EXTINF:") }
        .compactMap { Double($0.dropFirst(8).prefix { $0 != "," }) }
        .reduce(0, +)
    let tags = Set(playlistLines.filter { $0.hasPrefix("#EXT-X-") }.map { String($0.prefix { $0 != ":" }) })
    print("     media playlist of the last variant: HTTP \(playlistStatus), \(segments.count) segments, \(Int(length)) s,"
        + " tags \(tags.sorted().joined(separator: " "))")
    guard !segments.isEmpty else { return }
    var results: [String] = []
    for position in [0, segments.count / 4, segments.count / 2, segments.count * 3 / 4, segments.count - 1] {
        guard let url = URL(string: segments[position], relativeTo: playlistURL) else { continue }
        let (bytes, status) = await fetch(url)
        results.append("#\(position)→\(status) (\(bytes.count / 1000) kB)")
    }
    print("     whole segments at five depths: \(results.joined(separator: ", "))")
}

// MARK: - PageStreamsProbeScript

enum PageStreamsProbeScript {
    /// Runs before the page's own scripts: counts what the player appends to each source buffer,
    /// and keeps the page silent.
    static let hook = """
    (() => {
      const onlyAVC = __ONLY_AVC__;
      const probe = window.__spectoProbe = { buffers: [], sourceClasses: [] };

      const muted = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'muted');
      const volume = Object.getOwnPropertyDescriptor(HTMLMediaElement.prototype, 'volume');
      Object.defineProperty(HTMLMediaElement.prototype, 'muted', {
        configurable: true, get() { return muted.get.call(this); }, set(_) { muted.set.call(this, true); },
      });
      Object.defineProperty(HTMLMediaElement.prototype, 'volume', {
        configurable: true, get() { return volume.get.call(this); }, set(_) { volume.set.call(this, 0); },
      });
      const play = HTMLMediaElement.prototype.play;
      HTMLMediaElement.prototype.play = function () { muted.set.call(this, true); return play.call(this); };

      const acceptable = (type) => !onlyAVC || /avc1|mp4a/.test(String(type));
      for (const name of ['MediaSource', 'ManagedMediaSource']) {
        const source = window[name];
        if (!source) continue;
        probe.sourceClasses.push(name);
        if (Object.prototype.hasOwnProperty.call(source.prototype, 'addSourceBuffer')) {
          const add = source.prototype.addSourceBuffer;
          source.prototype.addSourceBuffer = function (type) {
            const buffer = add.call(this, type);
            buffer.__specto = { type: String(type), source: name, bytes: 0, appends: 0, aborts: 0, boxes: [] };
            probe.buffers.push(buffer.__specto);
            return buffer;
          };
        }
        const supported = source.isTypeSupported;
        source.isTypeSupported = function (type) { return acceptable(type) && supported.call(this, type); };
      }
      const canPlay = HTMLMediaElement.prototype.canPlayType;
      HTMLMediaElement.prototype.canPlayType = function (type) { return acceptable(type) ? canPlay.call(this, type) : ''; };
      if (onlyAVC && navigator.mediaCapabilities) {
        const decodingInfo = navigator.mediaCapabilities.decodingInfo.bind(navigator.mediaCapabilities);
        navigator.mediaCapabilities.decodingInfo = (config) => {
          const type = (config.video && config.video.contentType) || (config.audio && config.audio.contentType) || '';
          return acceptable(type)
            ? decodingInfo(config)
            : Promise.resolve({ supported: false, smooth: false, powerEfficient: false, configuration: config });
        };
      }

      const append = SourceBuffer.prototype.appendBuffer;
      SourceBuffer.prototype.appendBuffer = function (data) {
        const info = this.__specto;
        if (info) {
          info.bytes += data.byteLength;
          info.appends += 1;
          if (info.boxes.length < 14) {
            const bytes = data instanceof ArrayBuffer ? new Uint8Array(data) : new Uint8Array(data.buffer, data.byteOffset, data.byteLength);
            const name = bytes.length >= 8 ? String.fromCharCode(bytes[4], bytes[5], bytes[6], bytes[7]) : '';
            info.boxes.push((/^[a-z0-9 ]{4}$/i.test(name) ? name : 'part') + ':' + data.byteLength);
          }
        }
        return append.call(this, data);
      };
      const abort = SourceBuffer.prototype.abort;
      SourceBuffer.prototype.abort = function () {
        if (this.__specto) this.__specto.aborts += 1;
        return abort.call(this);
      };
    })();
    """

    /// The page's state as a JSON string. The manifest's URL goes to the probe and is not printed.
    static let state = """
    const probe = window.__spectoProbe || { buffers: [], sourceClasses: [] };
    const player = document.getElementById('movie_player');
    const video = document.querySelector('video');
    const response = (player && player.getPlayerResponse && player.getPlayerResponse()) || window.ytInitialPlayerResponse || null;
    const streaming = (response && response.streamingData) || null;
    const formats = (streaming && streaming.adaptiveFormats) || [];
    const ranges = [];
    let covered = 0;
    if (video) {
      for (let i = 0; i < video.buffered.length; i++) {
        ranges.push([Math.round(video.buffered.start(i)), Math.round(video.buffered.end(i))]);
        covered = Math.max(covered, video.buffered.end(i));
      }
    }
    return JSON.stringify({
      ready: !!(player && video),
      title: document.title,
      visibility: document.visibilityState,
      client: window.ytcfg && ytcfg.get ? ytcfg.get('INNERTUBE_CLIENT_NAME') : null,
      clientVersion: window.ytcfg && ytcfg.get ? ytcfg.get('INNERTUBE_CLIENT_VERSION') : null,
      status: response && response.playabilityStatus ? response.playabilityStatus.status : null,
      reason: response && response.playabilityStatus ? (response.playabilityStatus.reason || null) : null,
      length: response && response.videoDetails ? response.videoDetails.lengthSeconds : null,
      streamingKeys: streaming ? Object.keys(streaming).sort() : [],
      hls: streaming && typeof streaming.hlsManifestUrl === 'string' ? streaming.hlsManifestUrl : null,
      adaptive: formats.length,
      withURL: formats.filter((f) => f.url).length,
      ciphered: formats.filter((f) => f.signatureCipher).length,
      sourceClasses: probe.sourceClasses,
      ad: !!(player && player.classList.contains('ad-showing')),
      time: video ? video.currentTime : null,
      paused: video ? video.paused : null,
      readyState: video ? video.readyState : null,
      height: video ? video.videoHeight : null,
      source: video ? String(video.currentSrc || '').slice(0, 5) : null,
      quality: player && player.getPlaybackQuality ? player.getPlaybackQuality() : null,
      levels: player && player.getAvailableQualityLevels ? player.getAvailableQualityLevels() : [],
      ranges, covered,
      bytes: probe.buffers.reduce((sum, b) => sum + b.bytes, 0),
      buffers: probe.buffers,
    });
    """

    /// Puts the playhead near the end of what is buffered around it.
    static let hop = """
    const video = document.querySelector('video');
    const player = document.getElementById('movie_player');
    if (!video || (player && player.classList.contains('ad-showing'))) { return false; }
    for (let i = 0; i < video.buffered.length; i++) {
      const start = video.buffered.start(i), end = video.buffered.end(i);
      if (video.currentTime >= start - 0.5 && video.currentTime <= end && end - video.currentTime > 3 && end < video.duration - 1) {
        video.currentTime = end - 0.5;
        return true;
      }
    }
    return false;
    """

    static func summary(of state: [String: Any]) -> String {
        let ranges = (state["ranges"] as? [[Int]] ?? []).map { "\($0.first ?? 0)–\($0.last ?? 0)" }.joined(separator: ", ")
        let time = (state["time"] as? Double).map { String(format: "%.0f", $0) } ?? "?"
        return "time \(time) s, paused \(state["paused"] as? Bool ?? true), ad \(state["ad"] as? Bool ?? false),"
            + " src \(state["source"] as? String ?? "?"), \(state["height"] as? Int ?? 0)p (\(state["quality"] as? String ?? "?")),"
            + " buffered [\(ranges)], \(Int((state["bytes"] as? Double ?? 0) / 1000)) kB appended"
    }
}
