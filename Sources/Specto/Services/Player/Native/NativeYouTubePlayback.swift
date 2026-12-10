import AppKit
import AVFoundation
import Observation
import WebKit

// MARK: - NativeYouTubePlayback

/// PROTOTYPE, not for merging. Plays a YouTube video in `AVPlayer`, with no web page under it,
/// when YouTube gives a signed-out HLS manifest for it, and hands the video to the watch-page web
/// view otherwise or when the stream fails.
///
/// - `SPECTO_PLAYER=native`: try the native player first.
/// - `SPECTO_PLAYER=webwrap`: always the web view, through this wrapper: the baseline for
///   measuring, with the same trace and script.
/// - unset: this type isn't used; `YouTubePlayerService` drives the web view directly.
///
/// Debug-only measuring aids (all optional): `SPECTO_PROTO_URL` opens a link a few seconds after
/// launch; `SPECTO_PROTO_SCRIPT` (e.g. `seek@40,stop@110`) seeks to the middle and stops at those
/// seconds after the first frame; `SPECTO_PROTO_TRACE=1` writes timestamps to
/// `NSTemporaryDirectory()/specto-proto-trace.txt`.
@MainActor
@Observable
final class NativeYouTubePlayback: YouTubeWatchPlaybackControlling {
    static let shared = NativeYouTubePlayback()

    enum Preference: String {
        case native
        case webwrap
    }

    /// Debug builds only: release builds always use the web view directly.
    static let preference: Preference? = {
        #if DEBUG
            ProcessInfo.processInfo.environment["SPECTO_PLAYER"].flatMap(Preference.init(rawValue:))
        #else
            nil
        #endif
    }()

    enum Mode: Equatable {
        case idle
        case resolving
        case native
        case web
    }

    /// Which surface shows the video. The surface views read it, so a switch moves the picture.
    private(set) var mode: Mode = .idle

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored let surfaceView = NativePlayerSurfaceView()
    @ObservationIgnored private var web: YouTubeWatchWebView {
        YouTubeWatchWebView.shared
    }

    @ObservationIgnored private weak var service: YouTubePlayerService?
    @ObservationIgnored private weak var webKitManager: WebKitManager?
    @ObservationIgnored private var usesCookieFreeDataStore = false
    @ObservationIgnored private var videoId: String?
    @ObservationIgnored private var stream: NativeYouTubeStream?
    @ObservationIgnored private var resolveTask: Task<Void, Never>?
    @ObservationIgnored private let resolver = NativeYouTubeStreamResolver()
    @ObservationIgnored private weak var currentContainer: NSView?
    @ObservationIgnored private var itemObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemNotifications: [NSObjectProtocol] = []
    @ObservationIgnored private var layerObservation: NSKeyValueObservation?
    @ObservationIgnored private var statusObservation: NSKeyValueObservation?
    @ObservationIgnored private var timeObserver: Any?
    /// A seek that finished and hasn't been reported yet: the service waits for it.
    @ObservationIgnored private var appliedSeek: (target: Double, videoId: String)?
    /// A seek or pause that arrived while the stream was still resolving: applied when it starts.
    @ObservationIgnored private var resolvingSeek: Double?
    @ObservationIgnored private var pausedWhileResolving = false
    @ObservationIgnored private var rate: Float = 1
    @ObservationIgnored private var volume: Float = 1
    @ObservationIgnored private let logger = DiagnosticsLogger.player
    @ObservationIgnored let trace = NativePlayerProtoTrace.shared

    private init() {
        self.surfaceView.playerLayer.player = self.player
        self.player.allowsExternalPlayback = true
        self.player.appliesMediaSelectionCriteriaAutomatically = false
        self.statusObservation = self.player.observe(\.timeControlStatus) { [weak self] _, _ in
            Task { @MainActor in
                self?.report()
                self?.trace.nativeStatusChanged(self?.player.timeControlStatus)
            }
        }
        self.layerObservation = self.surfaceView.playerLayer.observe(\.isReadyForDisplay) { [weak self] layer, _ in
            let ready = layer.isReadyForDisplay
            Task { @MainActor in
                if ready {
                    self?.trace.mark("first frame (native, layer ready for display)")
                }
            }
        }
        self.timeObserver = self.player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.25, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.report()
            }
        }
    }

    // MARK: Surface

    /// Puts the surface the current mode shows into `container`.
    func ensureInHierarchy(container: NSView, expectedVideoId: String?, selectedVideoId: String?) {
        self.currentContainer = container
        if self.mode == .web {
            self.surfaceView.removeFromSuperview()
            self.web.ensureInHierarchy(container: container, expectedVideoId: expectedVideoId, selectedVideoId: selectedVideoId)
            return
        }
        guard YouTubeWatchSurfaceAttachment.claim(
            surface: self.surfaceView, in: container,
            expectedVideoId: expectedVideoId, currentVideoId: selectedVideoId
        ) else { return }
        // The web view may still sit there from an earlier video; the native picture replaces it.
        for subview in container.subviews where subview is WKWebView {
            subview.removeFromSuperview()
        }
        self.surfaceView.frame = container.bounds
        self.surfaceView.autoresizingMask = [.width, .height]
    }

    private func setMode(_ mode: Mode) {
        guard mode != self.mode else { return }
        self.mode = mode
        if let container = self.currentContainer {
            self.ensureInHierarchy(container: container, expectedVideoId: nil, selectedVideoId: self.videoId)
        }
    }

    // MARK: YouTubeWatchPlaybackControlling

    func prepare(webKitManager: WebKitManager, playerService: YouTubePlayerService, usesCookieFreeDataStore: Bool) {
        self.webKitManager = webKitManager
        self.service = playerService
        self.usesCookieFreeDataStore = usesCookieFreeDataStore
        if self.mode == .web || Self.preference == .webwrap {
            self.web.prepare(webKitManager: webKitManager, playerService: playerService, usesCookieFreeDataStore: usesCookieFreeDataStore)
        }
    }

    func loadVideo(videoId: String) {
        guard videoId != self.videoId || self.mode == .idle else { return }
        self.start(videoId: videoId, startAt: nil)
    }

    func reloadVideo(videoId: String, resumeAt seconds: Double?) {
        self.start(videoId: videoId, startAt: seconds)
    }

    private func start(videoId: String, startAt: Double?) {
        self.resolveTask?.cancel()
        self.videoId = videoId
        self.trace.begin(videoId: videoId, preference: Self.preference?.rawValue ?? "unset")
        if Self.preference == .webwrap {
            self.playOnWeb(videoId: videoId, startAt: startAt, reason: "webwrap")
            return
        }
        self.unloadNative()
        self.resolvingSeek = nil
        self.pausedWhileResolving = false
        if self.mode == .web, self.web.webView != nil {
            // Stop the page's player; the web view itself stays for a later fallback.
            self.web.tearDown()
        }
        self.setMode(.resolving)
        self.resolveTask = Task { [weak self] in
            guard let self else { return }
            let stream = await self.resolver.resolve(videoId: videoId)
            guard !Task.isCancelled, self.videoId == videoId else { return }
            let startAt = self.resolvingSeek ?? startAt
            if let stream {
                self.trace.mark("resolved: native HLS from \(stream.client)")
                self.playNative(stream, startAt: startAt)
            } else {
                self.playOnWeb(videoId: videoId, startAt: startAt, reason: "no manifest")
            }
        }
    }

    private func playNative(_ stream: NativeYouTubeStream, startAt: Double?) {
        self.stream = stream
        let item = AVPlayerItem(url: stream.manifestURL)
        item.audioTimePitchAlgorithm = .timeDomain
        // Measuring aid: cap the variant to match the web player's resolution in a comparison.
        if let height = ProcessInfo.processInfo.environment["SPECTO_PROTO_MAX_HEIGHT"].flatMap(Double.init), height > 0 {
            item.preferredMaximumResolution = CGSize(width: height * 16 / 9, height: height)
        }
        self.observe(item)
        self.player.replaceCurrentItem(with: item)
        self.player.volume = self.volume
        if let startAt, startAt.isFinite, startAt > 1 {
            item.seek(to: CMTime(seconds: startAt, preferredTimescale: 600), completionHandler: nil)
            self.appliedSeek = (startAt, stream.videoId)
        }
        self.setMode(.native)
        self.player.defaultRate = self.rate
        if self.pausedWhileResolving {
            self.report()
        } else {
            self.player.play()
        }
    }

    private func playOnWeb(videoId: String, startAt: Double?, reason: String) {
        self.logger.info("NativeYouTubePlayback: web player (\(reason))")
        self.trace.mark("web player (\(reason))")
        self.unloadNative()
        self.setMode(.web)
        self.trace.mark("web fallback: manager \(self.webKitManager != nil), service \(self.service != nil), container \(self.currentContainer != nil)")
        guard let webKitManager = self.webKitManager, let service = self.service else { return }
        self.web.prepare(webKitManager: webKitManager, playerService: service, usesCookieFreeDataStore: self.usesCookieFreeDataStore)
        if let startAt {
            self.web.reloadVideo(videoId: videoId, resumeAt: startAt)
        } else {
            self.web.loadVideo(videoId: videoId)
        }
        if let container = self.currentContainer {
            self.web.ensureInHierarchy(container: container, expectedVideoId: nil, selectedVideoId: videoId)
        }
        self.trace.watchWebFallback()
    }

    @discardableResult
    func cancelPendingLoad() -> Bool {
        switch self.mode {
        case .web: return self.web.cancelPendingLoad()
        case .resolving:
            self.resolveTask?.cancel()
            self.videoId = nil
            self.setMode(.idle)
            return true
        case .native, .idle: return false
        }
    }

    func playPause() {
        if self.mode == .web {
            self.web.playPause()
        } else if self.mode == .resolving {
            self.pausedWhileResolving.toggle()
        } else if self.player.timeControlStatus == .paused {
            self.play()
        } else {
            self.pause()
        }
    }

    func play() {
        if self.mode == .web {
            self.web.play()
        } else if self.mode == .resolving {
            self.pausedWhileResolving = false
        } else {
            self.player.defaultRate = self.rate
            self.player.play()
        }
    }

    func pause() {
        if self.mode == .web {
            self.web.pause()
        } else if self.mode == .resolving {
            self.pausedWhileResolving = true
        } else {
            self.player.pause()
        }
    }

    func seek(to time: Double) {
        self.seekWithRecovery(to: time)
    }

    func seekWithRecovery(to seconds: Double) {
        guard self.mode != .web else {
            self.web.seekWithRecovery(to: seconds)
            return
        }
        if self.mode == .resolving, seconds.isFinite {
            self.resolvingSeek = max(0, seconds)
            return
        }
        guard let item = self.player.currentItem, seconds.isFinite, let videoId = self.videoId else { return }
        var target = max(0, seconds)
        if let window = self.liveWindow(of: item) {
            target = window.start.seconds + min(target, window.duration.seconds)
        }
        self.trace.seekBegan(target: seconds)
        let time = CMTime(seconds: target, preferredTimescale: 600)
        guard item.status == .readyToPlay else {
            // AVFoundation raises over a completion handler on an item that isn't ready yet.
            self.player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
            self.appliedSeek = (seconds, videoId)
            return
        }
        self.player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                guard let self, finished, self.videoId == videoId else { return }
                self.appliedSeek = (seconds, videoId)
                self.trace.mark("seek completed (native)")
                self.report()
            }
        }
    }

    func cancelPendingRecoverySeek() {
        if self.mode == .web {
            self.web.cancelPendingRecoverySeek()
        }
    }

    func markCurrentPlaybackOccurrenceEnded() {
        if self.mode == .web {
            self.web.markCurrentPlaybackOccurrenceEnded()
        }
    }

    func setVolume(_ volume: Double) {
        self.volume = Float(min(max(volume.isFinite ? volume : 1, 0), 1))
        self.player.volume = self.volume
        self.web.setVolume(volume)
    }

    func showAirPlayPicker(at screenPoint: CGPoint?) {
        if self.mode == .web {
            self.web.showAirPlayPicker(at: screenPoint)
        }
        // Native: AVPlayer allows AirPlay (`allowsExternalPlayback`), but opening the route menu
        // needs an AVRoutePickerView in the controls; the prototype has none.
    }

    func availableCaptionTracks() async -> [YouTubeCaptionTrack] {
        guard self.mode != .web else { return await self.web.availableCaptionTracks() }
        guard let group = await self.legibleGroup() else { return [] }
        return group.options.compactMap { option in
            guard let code = option.extendedLanguageTag ?? option.locale?.identifier else { return nil }
            return YouTubeCaptionTrack(languageCode: code, displayName: option.displayName)
        }
    }

    func currentCaptionLanguageCode() async -> String? {
        guard self.mode != .web else { return await self.web.currentCaptionLanguageCode() }
        guard let item = self.player.currentItem, let group = await self.legibleGroup() else { return nil }
        let option = item.currentMediaSelection.selectedMediaOption(in: group)
        return option?.extendedLanguageTag ?? option?.locale?.identifier ?? ""
    }

    func setCaptionTrack(languageCode: String?) {
        guard self.mode != .web else {
            self.web.setCaptionTrack(languageCode: languageCode)
            return
        }
        Task {
            guard let item = self.player.currentItem, let group = await self.legibleGroup() else { return }
            let option = languageCode.flatMap { code in
                group.options.first { ($0.extendedLanguageTag ?? $0.locale?.identifier) == code }
            }
            item.select(option, in: group)
        }
    }

    private func legibleGroup() async -> AVMediaSelectionGroup? {
        guard let asset = self.player.currentItem?.asset else { return nil }
        return try? await asset.loadMediaSelectionGroup(for: .legible)
    }

    func availableQualityLevels() async -> [String] {
        // Native: AVPlayer picks the variant itself (the prototype offers no choice).
        self.mode == .web ? await self.web.availableQualityLevels() : []
    }

    func currentQualityLevel() async -> String? {
        self.mode == .web ? await self.web.currentQualityLevel() : nil
    }

    func setQualityLevel(_ level: String) {
        if self.mode == .web {
            self.web.setQualityLevel(level)
        }
    }

    func availableAudioTracks() async -> [YouTubeAudioTrack] {
        self.mode == .web ? await self.web.availableAudioTracks() : []
    }

    func currentAudioTrackID() async -> String? {
        self.mode == .web ? await self.web.currentAudioTrackID() : nil
    }

    func setAudioTrack(id: String) {
        if self.mode == .web {
            self.web.setAudioTrack(id: id)
        }
    }

    func availablePlaybackRates() async -> [Double] {
        self.mode == .web ? await self.web.availablePlaybackRates() : [0.25, 0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    }

    func currentPlaybackRate() async -> Double? {
        self.mode == .web ? await self.web.currentPlaybackRate() : Double(self.rate)
    }

    func setPlaybackRate(_ rate: Double) {
        guard self.mode != .web else {
            self.web.setPlaybackRate(rate)
            return
        }
        guard rate.isFinite, rate > 0 else { return }
        self.rate = Float(rate)
        self.player.defaultRate = self.rate
        if self.player.rate != 0 {
            self.player.rate = self.rate
        }
    }

    func storyboardSpec(expectedVideoId: String?) async -> String? {
        guard self.mode != .web else { return await self.web.storyboardSpec(expectedVideoId: expectedVideoId) }
        guard expectedVideoId == nil || expectedVideoId == self.stream?.videoId else { return nil }
        return self.stream?.storyboardSpec
    }

    func tearDown() {
        self.resolveTask?.cancel()
        self.unloadNative()
        if self.web.webView != nil {
            self.web.tearDown()
        }
        self.videoId = nil
        self.setMode(.idle)
        self.trace.mark("teardown")
    }

    // MARK: Native player state

    private func unloadNative() {
        self.itemObservations.forEach { $0.invalidate() }
        self.itemObservations = []
        self.itemNotifications.forEach(NotificationCenter.default.removeObserver)
        self.itemNotifications = []
        self.appliedSeek = nil
        self.stream = nil
        self.player.replaceCurrentItem(with: nil)
    }

    private func observe(_ item: AVPlayerItem) {
        self.itemObservations = [
            item.observe(\.status) { [weak self, weak item] _, _ in
                Task { @MainActor in
                    guard let self, let item, self.player.currentItem === item else { return }
                    if item.status == .failed {
                        self.streamFailed(item.error)
                    } else {
                        self.report()
                    }
                }
            },
        ]
        let center = NotificationCenter.default
        self.itemNotifications = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, let videoId = self.videoId else { return }
                    self.trace.mark("ended (native)")
                    self.service?.handleVideoEnded(videoId: videoId, isNativeTerminal: true)
                }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] note in
                let error = note.userInfo?[AVPlayerItemFailedToPlayToEndTimeErrorKey] as? Error
                MainActor.assumeIsolated {
                    self?.streamFailed(error)
                }
            },
        ]
    }

    /// The stream stopped serving: the web player takes over where it was.
    private func streamFailed(_ error: Error?) {
        guard self.mode == .native, let videoId = self.videoId else { return }
        let position = self.player.currentTime().seconds
        self.logger.error("NativeYouTubePlayback: stream failed: \(error?.localizedDescription ?? "no reason")")
        let nsError = error as NSError?
        let last = self.player.currentItem?.errorLog()?.events.last
        self.trace.mark(
            "native error \(nsError?.domain ?? "-") \(nsError?.code ?? 0); error log: HTTP \(last?.errorStatusCode ?? 0) "
                + "\(last?.errorDomain ?? "-") \(last?.errorComment ?? "-"), \(self.player.currentItem?.errorLog()?.events.count ?? 0) entries"
        )
        // A live stream resumes at the live edge, not at the old window position.
        let resume = self.stream?.isLive == true ? nil : position
        self.playOnWeb(videoId: videoId, startAt: resume.flatMap { $0.isFinite && $0 > 1 ? $0 : nil }, reason: "stream failed")
    }

    private func liveWindow(of item: AVPlayerItem) -> CMTimeRange? {
        guard self.stream?.isLive == true || item.duration.isIndefinite,
              let range = item.seekableTimeRanges.last?.timeRangeValue,
              range.duration.seconds.isFinite
        else { return nil }
        return range
    }

    /// Tells the service what the native player is doing, as the page's observer script does.
    private func report() {
        guard self.mode == .native, let service = self.service, let videoId = self.videoId,
              let item = self.player.currentItem
        else { return }
        let position = self.player.currentTime().seconds
        var progress = position.isFinite ? max(position, 0) : 0
        var duration = item.duration.seconds
        var isLiveDvr = false
        if let window = self.liveWindow(of: item) {
            duration = window.duration.seconds
            progress = min(max(position - window.start.seconds, 0), duration)
            isLiveDvr = duration > 60
        } else if !duration.isFinite || duration <= 0 {
            duration = self.stream?.duration ?? 0
        }
        var update = YouTubePlayerService.PlaybackUpdate(
            isPlaying: self.player.timeControlStatus != .paused,
            progress: progress,
            duration: duration
        )
        update.hasReadyMedia = item.status == .readyToPlay
        update.hasMediaError = item.status == .failed
        update.videoId = videoId
        update.boundVideoId = videoId
        update.isLive = self.stream?.isLive ?? false
        update.isLiveDvr = isLiveDvr
        if let appliedSeek = self.appliedSeek, appliedSeek.videoId == videoId {
            update.didApplyPendingSeek = true
            update.pendingSeekTarget = appliedSeek.target
            update.pendingSeekVideoId = videoId
            self.appliedSeek = nil
        }
        service.updatePlaybackState(update)
    }
}

// MARK: - NativePlayerSurfaceView

/// The view the native player draws in: a layer-hosting view whose layer is an `AVPlayerLayer`.
final class NativePlayerSurfaceView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.playerLayer.videoGravity = .resizeAspect
        self.playerLayer.backgroundColor = NSColor.black.cgColor
        self.layer = self.playerLayer
        self.wantsLayer = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}
