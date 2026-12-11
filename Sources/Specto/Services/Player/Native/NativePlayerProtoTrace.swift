import AVFoundation
import Foundation

// MARK: - NativePlayerProtoTrace

/// PROTOTYPE measuring aid for `NativeYouTubePlayback`, active only with the `SPECTO_PROTO_*`
/// environment variables. Writes timestamped lines to `NSTemporaryDirectory()` (the sandbox
/// blocks other paths) and runs a short script so web and native runs do the same things:
///
/// - `SPECTO_PROTO_URL`: a link opened 4 s after launch.
/// - `SPECTO_PROTO_SCRIPT`: `seek@40,stop@110` seeks to the middle 40 s after the first frame and
///   stops 110 s after it.
/// - `SPECTO_PROTO_TRACE=1`: write the trace.
///
/// "First frame" for both players is the service's view: playing, with progress past zero, no
/// ad showing. The native player also marks when its layer has a frame to show.
@MainActor
final class NativePlayerProtoTrace {
    static let shared = NativePlayerProtoTrace()

    weak var service: YouTubePlayerService?
    private var isAttached = false

    /// Called once by the service at launch: opens the launch link and starts the audio-only run.
    func attach(service: YouTubePlayerService) {
        self.service = service
        guard !self.isAttached else { return }
        self.isAttached = true
        self.scheduleLaunchURL()
        self.startAudioOnlyIfAsked()
    }

    private let environment = ProcessInfo.processInfo.environment
    private var handle: FileHandle?
    private var started = Date()
    private var pollTask: Task<Void, Never>?
    private var scriptTask: Task<Void, Never>?
    private var seekStarted: Date?
    private var seekTarget: Double?
    private var nativePlayingMarked = false

    private var isEnabled: Bool {
        self.environment["SPECTO_PROTO_TRACE"] == "1"
    }

    private init() {
        guard self.environment["SPECTO_PROTO_TRACE"] == "1" else { return }
        let url = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("specto-proto-trace.txt")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        self.handle = try? FileHandle(forWritingTo: url)
        self.write("launch pid=\(ProcessInfo.processInfo.processIdentifier)")
    }

    /// `SPECTO_PROTO_AUDIO=<videoId>`: plays only the sound of the video's HLS stream (its AAC
    /// rendition) in a bare `AVPlayer`, with no UI and no web view: the YouTube Music case.
    private var audioPlayer: AVPlayer?

    func startAudioOnlyIfAsked() {
        guard let videoId = self.environment["SPECTO_PROTO_AUDIO"] else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            self.started = Date()
            self.write("audio-only \(videoId) t0")
            guard let stream = await NativeYouTubeStreamResolver().resolve(videoId: videoId),
                  let audioURL = await Self.audioRendition(of: stream.manifestURL)
            else {
                self.write("audio-only: no HLS sound rendition")
                return
            }
            self.mark("resolved audio rendition from \(stream.client)")
            let player = AVPlayer(url: audioURL)
            self.audioPlayer = player
            player.play()
            let deadline = Date().addingTimeInterval(20)
            while player.timeControlStatus != .playing || player.currentTime().seconds < 0.05 {
                if player.currentItem?.status == .failed || Date() > deadline {
                    let error = player.currentItem?.error as NSError?
                    self.write("audio-only: never played (\(error?.domain ?? "timeout") \(error?.code ?? 0))")
                    player.replaceCurrentItem(with: nil)
                    self.audioPlayer = nil
                    return
                }
                try? await Task.sleep(for: .milliseconds(20))
            }
            self.mark("first content playing")
            if let stop = self.environment["SPECTO_PROTO_SCRIPT"]?.split(separator: ",").first(where: { $0.hasPrefix("stop@") }),
               let seconds = Double(stop.dropFirst(5))
            {
                try? await Task.sleep(for: .seconds(seconds))
                self.write("script stop at +\(Int(seconds)) s after first frame")
                player.replaceCurrentItem(with: nil)
                self.audioPlayer = nil
            }
        }
    }

    /// The URI of the master playlist's AAC-LC (`mp4a.40.2`) sound rendition.
    private static func audioRendition(of manifest: URL) async -> URL? {
        guard let (data, _) = try? await URLSession.shared.data(from: manifest),
              let text = String(bytes: data, encoding: .utf8)
        else { return nil }
        let lines = text.split(whereSeparator: \.isNewline).map(String.init)
        let fullRateGroups = Set(lines.filter { $0.hasPrefix("#EXT-X-STREAM-INF:") && $0.contains("mp4a.40.2") }
            .compactMap { line in line.range(of: #"AUDIO="([^"]+)""#, options: .regularExpression).map { String(line[$0].dropFirst(7).dropLast()) } })
        for line in lines where line.hasPrefix("#EXT-X-MEDIA:") && line.contains("TYPE=AUDIO") {
            guard let group = line.range(of: #"GROUP-ID="([^"]+)""#, options: .regularExpression).map({ String(line[$0].dropFirst(10).dropLast()) }),
                  fullRateGroups.isEmpty || fullRateGroups.contains(group),
                  let uri = line.range(of: #"URI="([^"]+)""#, options: .regularExpression).map({ String(line[$0].dropFirst(5).dropLast()) })
            else { continue }
            return URL(string: uri, relativeTo: manifest)?.absoluteURL
        }
        return nil
    }

    func scheduleLaunchURL() {
        guard let string = self.environment["SPECTO_PROTO_URL"], let url = URL(string: string) else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            self.write("open url")
            NotificationCenter.default.post(name: .spectoOpenURLs, object: [url])
        }
    }

    func begin(videoId: String, preference: String) {
        guard self.isEnabled else { return }
        self.started = Date()
        self.nativePlayingMarked = false
        self.write("load \(videoId) preference=\(preference) t0")
        self.pollTask?.cancel()
        self.pollTask = Task { @MainActor [weak self] in
            var sawAny = false
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(20))
                guard let self, let service = self.service else { continue }
                if service.isPlaying, service.progress > 0.05 {
                    if !sawAny {
                        sawAny = true
                        self.mark("first playing (any, ad=\(service.isShowingAd))")
                    }
                    if !service.isShowingAd {
                        self.mark("first content playing")
                        self.runScript()
                        return
                    }
                }
            }
        }
    }

    func mark(_ event: String) {
        guard self.isEnabled else { return }
        let elapsed = Int(Date().timeIntervalSince(self.started) * 1000)
        self.write("+\(elapsed) ms \(event)")
    }

    func nativeStatusChanged(_ status: AVPlayer.TimeControlStatus?) {
        guard self.isEnabled, status == .playing, !self.nativePlayingMarked else { return }
        self.nativePlayingMarked = true
        self.mark("native timeControlStatus playing")
    }

    func seekBegan(target: Double) {
        self.mark("seek issued to \(Int(target)) s")
    }

    private func runScript() {
        guard let script = self.environment["SPECTO_PROTO_SCRIPT"] else { return }
        let steps = script.split(separator: ",").compactMap { step -> (String, Double)? in
            let parts = step.split(separator: "@")
            guard parts.count == 2, let seconds = Double(parts[1]) else { return nil }
            return (String(parts[0]), seconds)
        }
        let firstFrame = Date()
        self.scriptTask?.cancel()
        self.scriptTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(10))
            await self?.logResolution()
            for (action, at) in steps.sorted(by: { $0.1 < $1.1 }) {
                let wait = at - Date().timeIntervalSince(firstFrame)
                if wait > 0 {
                    try? await Task.sleep(for: .seconds(wait))
                }
                guard let self, !Task.isCancelled, let service = self.service else { return }
                switch action {
                case "seek":
                    let target = (service.duration * 0.5).rounded()
                    self.write("script seek at +\(Int(at)) s after first frame")
                    self.seekStarted = Date()
                    self.seekTarget = target
                    service.seek(to: target)
                    await self.waitForSeek(service: service, target: target)
                case "stop":
                    self.write("script stop at +\(Int(at)) s after first frame")
                    service.stop()
                default:
                    break
                }
            }
        }
    }

    /// The web player's state 3, 10 and 20 s after a fallback: whether the page loaded and plays.
    func watchWebFallback() {
        guard self.isEnabled else { return }
        Task { @MainActor [weak self] in
            for delay in [3, 7, 10] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, let service = self.service else { return }
                let web = YouTubeWatchWebView.shared.webView
                let script = """
                (() => { const v = document.querySelector('#movie_player video') || document.querySelector('video');
                  return `${document.readyState} ${location.pathname} video=${!!v} paused=${v ? v.paused : '-'} t=${v ? v.currentTime.toFixed(1) : '-'} ready=${v ? v.readyState : '-'}`; })()
                """
                let page = await (try? web?.evaluateJavaScript(script)) as? String ?? "no page"
                self.mark(
                    "web fallback state: in window \(web?.window != nil), page \(page); service isPlaying \(service.isPlaying), "
                        + "progress \(Int(service.progress)), ad \(service.isShowingAd)"
                )
            }
        }
    }

    /// What each player is decoding 10 s in: the native item's size and variant bitrate, or the
    /// page video's size and YouTube's quality label.
    private func logResolution() async {
        // The web baseline must not create the native player: check the switch first.
        if NativeYouTubePlayback.preference == .native, NativeYouTubePlayback.shared.mode == .native,
           let item = NativeYouTubePlayback.shared.player.currentItem
        {
            let size = item.presentationSize
            let event = item.accessLog()?.events.last
            let indicated = Int((event?.indicatedBitrate ?? 0) / 1000)
            let observed = Int((event?.observedBitrate ?? 0) / 1000)
            self.write("resolution native \(Int(size.width))x\(Int(size.height)), variant \(indicated) kb/s, observed \(observed) kb/s")
            return
        }
        guard let webView = YouTubeWatchWebView.shared.webView else { return }
        let script = """
        (() => { const v = document.querySelector('#movie_player video') || document.querySelector('video');
          const p = document.querySelector('#movie_player');
          const q = p && p.getPlaybackQuality ? p.getPlaybackQuality() : '';
          return v ? `${v.videoWidth}x${v.videoHeight} ${q}` : ''; })()
        """
        let text = await (try? webView.evaluateJavaScript(script)) as? String ?? "?"
        self.write("resolution web \(text)")
    }

    /// When the player plays again near the target. The web player's page finishes the seek and
    /// then stays paused (Specto's seek sets `video.currentTime` behind YouTube's player); its
    /// time is when the page has seeked, then an explicit resume is timed apart.
    private func waitForSeek(service: YouTubePlayerService, target: Double) async {
        guard let seekStarted else { return }
        let deadline = Date().addingTimeInterval(20)
        var landed: Double?
        var pageSeekedAt: Date?
        var resumedAt: Date?
        var pagePlayingLogged = false
        let isWeb = NativeYouTubePlayback.preference != .native || NativeYouTubePlayback.shared.mode == .web
        while Date() < deadline {
            try? await Task.sleep(for: .milliseconds(10))
            let near = abs(service.progress - target) < 2
            if near, landed == nil {
                landed = service.progress
            }
            if let landed, near, service.isPlaying, service.progress > landed + 0.05 {
                let elapsed = Int(Date().timeIntervalSince(seekStarted) * 1000)
                let resumed = resumedAt.map { ", \(Int(Date().timeIntervalSince($0) * 1000)) ms after an explicit resume" } ?? ""
                self.write("seek landed and playing after \(elapsed) ms (target \(Int(target)) s)\(resumed)")
                return
            }
            guard isWeb, !pagePlayingLogged, let webView = YouTubeWatchWebView.shared.webView else { continue }
            let script = """
            (() => { const v = document.querySelector('#movie_player video') || document.querySelector('video');
              return v ? JSON.stringify({t: v.currentTime, paused: v.paused, seeking: v.seeking, ready: v.readyState}) : ''; })()
            """
            guard let text = await (try? webView.evaluateJavaScript(script)) as? String,
                  let state = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
                  let time = state["t"] as? Double
            else { continue }
            let seeked = state["seeking"] as? Bool == false && (state["ready"] as? Int ?? 0) >= 3 && abs(time - target) < 2
            if seeked, pageSeekedAt == nil {
                pageSeekedAt = Date()
                self.write("page seeked (ready, paused=\(state["paused"] as? Bool ?? false)) after \(Int(Date().timeIntervalSince(seekStarted) * 1000)) ms")
            }
            if resumedAt == nil, let pageSeekedAt, Date().timeIntervalSince(pageSeekedAt) > 1, state["paused"] as? Bool == true {
                self.write("page still paused 1 s after the seek: resuming")
                resumedAt = Date()
                service.resume()
            }
            if let resumedAt, state["paused"] as? Bool == false {
                pagePlayingLogged = true
                let elapsed = Int(Date().timeIntervalSince(resumedAt) * 1000)
                self.write("page video playing \(elapsed) ms after the resume (service isPlaying=\(service.isPlaying))")
            }
        }
        self.write("seek did not land within 20 s (service isPlaying=\(service.isPlaying), progress \(Int(service.progress)) s)")
    }

    private func write(_ line: String) {
        guard let handle else { return }
        let epoch = Int(Date().timeIntervalSince1970 * 1000)
        handle.write(Data("\(epoch) \(line)\n".utf8))
        try? handle.synchronize()
    }
}

// MARK: - YouTubePlayerService hooks

/// PROTOTYPE measuring hooks, kept out of the service's body. Debug builds only, and inert unless
/// `SPECTO_PROTO_TRACE=1`.
extension YouTubePlayerService {
    func attachNativePlayerProtoTrace() {
        #if DEBUG
            if ProcessInfo.processInfo.environment["SPECTO_PROTO_TRACE"] == "1" {
                NativePlayerProtoTrace.shared.attach(service: self)
            }
        #endif
    }

    /// The unwrapped web player's load: the same trace as the wrapper's, for the baseline runs.
    func traceUnwrappedWebLoad(videoId: String) {
        #if DEBUG
            if NativeYouTubePlayback.preference == nil, ProcessInfo.processInfo.environment["SPECTO_PROTO_TRACE"] == "1" {
                NativePlayerProtoTrace.shared.begin(videoId: videoId, preference: "default")
            }
        #endif
    }
}
