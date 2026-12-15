import AVFoundation
import AVKit
import Observation
import UIKit

// MARK: - PlayerLayerView

/// The native view the video is drawn in. There is one, and whichever part of the app shows the
/// video takes it (`YouTubeWatchSurfaceView`).
final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass {
        AVPlayerLayer.self
    }

    /// The view's own layer, which `layerClass` makes a player layer.
    private(set) lazy var playerLayer: AVPlayerLayer = (self.layer as? AVPlayerLayer) ?? AVPlayerLayer()
}

// MARK: - NativeVideoPlayer

/// Plays a video's HLS stream with the system's own player.
///
/// This is what gives the iPhone and iPad app Picture in Picture, sound with the screen locked,
/// AirPlay, and captions the system draws (also in Picture in Picture). It knows nothing of
/// YouTube: `MobilePlaybackController` finds the stream, hands it over, and reports what happens
/// here to `YouTubePlayerService`.
@MainActor
@Observable
final class NativeVideoPlayer: NSObject {
    static let shared = NativeVideoPlayer()

    /// What the player is doing right now, in the terms `YouTubePlayerService` keeps.
    struct Snapshot {
        var isPlaying = false
        var progress: Double = 0
        var duration: Double = 0
        var isReady = false
        var isLive = false
        /// A live stream that can be wound back; progress and duration count within that window.
        var isLiveDvr = false
    }

    /// Waiting for the network while it should be playing.
    private(set) var isBuffering = false
    /// How far ahead the video is already loaded, in seconds from its start.
    private(set) var bufferedUntil: Double = 0
    private(set) var isPictureInPicturePossible = false
    private(set) var isPictureInPictureActive = false
    /// The picture is on an AirPlay screen.
    private(set) var isExternalPlaybackActive = false
    /// The picture's own shape, once known; 16:9 until then.
    private(set) var aspectRatio: CGFloat = 16 / 9
    /// Whether the picture is cropped to fill the screen (pinched out in full screen).
    var fillsScreen = false {
        didSet {
            self.layerView.playerLayer.videoGravity = self.fillsScreen ? .resizeAspectFill : .resizeAspect
        }
    }

    /// Whether leaving the app with a video playing moves it into Picture in Picture.
    var startsPictureInPictureAutomatically = true {
        didSet {
            self.pictureInPicture?.canStartPictureInPictureAutomaticallyFromInline = self.startsPictureInPictureAutomatically
        }
    }

    @ObservationIgnored let player = AVPlayer()
    @ObservationIgnored let layerView = PlayerLayerView()

    /// Something about playback changed (also about twice a second while it plays).
    @ObservationIgnored var onChange: (() -> Void)?
    /// The video played to its end.
    @ObservationIgnored var onEnded: (() -> Void)?
    /// The stream stopped serving.
    @ObservationIgnored var onFailure: (() -> Void)?
    /// Picture in Picture is closing with "back to the app": show the video's page again.
    @ObservationIgnored var onRestoreInterface: (() -> Void)?

    @ObservationIgnored private(set) var stream: YouTubeDirectStream?
    @ObservationIgnored private var pictureInPicture: AVPictureInPictureController?
    @ObservationIgnored private var playerObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemObservations: [NSKeyValueObservation] = []
    @ObservationIgnored private var itemNotifications: [NSObjectProtocol] = []
    @ObservationIgnored private var timeObserver: Any?
    @ObservationIgnored private var legibleGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var audibleGroup: AVMediaSelectionGroup?
    @ObservationIgnored private var mediaOptionsTask: Task<Void, Never>?
    @ObservationIgnored private var hasLoadedMediaOptions = false
    /// The tallest picture the viewer allows; nil lets the player choose.
    @ObservationIgnored private var maximumHeight: Int?
    @ObservationIgnored private var rate: Float = 1
    @ObservationIgnored private var isBoosting = false
    @ObservationIgnored private let logger = DiagnosticsLogger.player

    override private init() {
        super.init()
        self.layerView.backgroundColor = .black
        self.layerView.playerLayer.player = self.player
        self.layerView.playerLayer.videoGravity = .resizeAspect
        self.player.allowsExternalPlayback = true
        // Keep the sound going when the app leaves the screen or the phone is locked.
        self.player.audiovisualBackgroundPlaybackPolicy = .continuesIfPossible
        // The viewer picks captions and the audio track in Specto; the system's own guesses
        // (a dub in the phone's language, captions from Accessibility) would fight that.
        self.player.appliesMediaSelectionCriteriaAutomatically = false
        self.observePlayer()
        self.setUpPictureInPicture()
    }

    // MARK: Loading

    /// Opens `stream`, at `startAt` seconds when given, and plays it unless `plays` is off.
    func load(_ stream: YouTubeDirectStream, startAt: Double?, plays: Bool) {
        self.unloadItem()
        self.stream = stream
        let asset = AVURLAsset(url: stream.manifestURL)
        let item = AVPlayerItem(asset: asset)
        // Speech stays intelligible at other speeds.
        item.audioTimePitchAlgorithm = .timeDomain
        self.applyMaximumHeight(to: item)
        self.observe(item)
        self.player.replaceCurrentItem(with: item)
        if let startAt, startAt.isFinite, startAt > 1 {
            item.seek(to: CMTime(seconds: startAt, preferredTimescale: 600), completionHandler: nil)
        }
        self.mediaOptionsTask = Task { [weak self] in
            await self?.loadMediaOptions(asset: asset, item: item)
        }
        if plays {
            self.play()
        }
        self.onChange?()
    }

    /// Lets go of the video; the layer shows black.
    func unload() {
        self.unloadItem()
        self.stream = nil
        self.isBuffering = false
        self.bufferedUntil = 0
        if self.isPictureInPictureActive {
            self.pictureInPicture?.stopPictureInPicture()
        }
    }

    private func unloadItem() {
        self.mediaOptionsTask?.cancel()
        self.mediaOptionsTask = nil
        self.itemObservations.forEach { $0.invalidate() }
        self.itemObservations = []
        self.itemNotifications.forEach(NotificationCenter.default.removeObserver)
        self.itemNotifications = []
        self.legibleGroup = nil
        self.audibleGroup = nil
        self.hasLoadedMediaOptions = false
        self.isBoosting = false
        self.player.replaceCurrentItem(with: nil)
    }

    var hasVideo: Bool {
        self.player.currentItem != nil
    }

    // MARK: Transport

    func play() {
        guard self.hasVideo else { return }
        PlaybackSession.activateAudio()
        self.player.defaultRate = self.rate
        self.player.play()
    }

    func pause() {
        self.player.pause()
    }

    /// Moves to `seconds`. For a live stream, seconds count from the start of what can be wound back.
    func seek(to seconds: Double) async {
        guard let item = self.player.currentItem, seconds.isFinite else { return }
        var target = max(0, seconds)
        if let window = self.liveWindow(of: item) {
            target = window.start.seconds + min(target, window.duration.seconds)
        }
        let time = CMTime(seconds: target, preferredTimescale: 600)
        if item.status == .readyToPlay {
            await self.player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
        } else {
            // A seek that is waited for takes a completion handler, and AVFoundation raises an
            // exception over one on an item that isn't ready to play yet. The controls are up
            // while a stream still loads, so a double tap can come that early.
            self.seekWithoutWaiting(to: time)
        }
        self.onChange?()
    }

    /// Not `async`, so that the seek without a completion handler is the one called.
    private func seekWithoutWaiting(to time: CMTime) {
        self.player.seek(to: time, toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func setVolume(_ volume: Double) {
        self.player.volume = Float(min(max(volume, 0), 1))
    }

    func setRate(_ rate: Double) {
        guard rate.isFinite, rate > 0 else { return }
        self.rate = Float(rate)
        self.player.defaultRate = self.rate
        if self.player.rate != 0, !self.isBoosting {
            self.player.rate = self.rate
        }
    }

    var currentRate: Double {
        Double(self.rate)
    }

    /// Plays at double speed for as long as the video is held down.
    func setBoosting(_ boosting: Bool) {
        guard boosting != self.isBoosting, self.player.rate != 0 || !boosting else { return }
        self.isBoosting = boosting
        if self.player.rate != 0 {
            self.player.rate = boosting ? max(2, self.rate) : self.rate
        }
    }

    // MARK: State

    var snapshot: Snapshot {
        guard let item = self.player.currentItem else { return Snapshot() }
        var snapshot = Snapshot()
        snapshot.isPlaying = self.player.timeControlStatus != .paused
        snapshot.isReady = item.status == .readyToPlay
        snapshot.isLive = self.stream?.isLive ?? false
        let position = self.player.currentTime().seconds
        if let window = self.liveWindow(of: item) {
            snapshot.duration = window.duration.seconds
            snapshot.progress = min(max(position - window.start.seconds, 0), window.duration.seconds)
            snapshot.isLiveDvr = window.duration.seconds > 60
        } else {
            let duration = item.duration.seconds
            snapshot.duration = duration.isFinite && duration > 0 ? duration : (self.stream?.duration ?? 0)
            snapshot.progress = position.isFinite ? max(position, 0) : 0
        }
        return snapshot
    }

    #if DEBUG
        /// For `-SpectoLiveTrace`: where the player is in the stream's own time, and what of it
        /// can be sought.
        var liveTrace: String {
            guard let item = self.player.currentItem else { return "no item" }
            let ranges = item.seekableTimeRanges.map(\.timeRangeValue).map {
                String(format: "%.1f–%.1f", $0.start.seconds, $0.end.seconds)
            }
            return String(
                format: "at %.1f, seekable [%@], status %d, rate %.1f, buffering %@",
                self.player.currentTime().seconds,
                ranges.joined(separator: ", "),
                self.player.timeControlStatus.rawValue,
                self.player.rate,
                self.isBuffering ? "yes" : "no"
            )
        }
    #endif

    /// The part of a live stream that can be wound back.
    private func liveWindow(of item: AVPlayerItem) -> CMTimeRange? {
        guard self.stream?.isLive == true || item.duration.isIndefinite,
              let range = item.seekableTimeRanges.last?.timeRangeValue,
              range.duration.seconds.isFinite
        else { return nil }
        return range
    }

    private func observePlayer() {
        self.playerObservations = [
            self.player.observe(\.timeControlStatus) { [weak self] _, _ in
                Task { @MainActor in self?.playbackStatusChanged() }
            },
            self.player.observe(\.isExternalPlaybackActive) { [weak self] player, _ in
                let isActive = player.isExternalPlaybackActive
                Task { @MainActor in self?.isExternalPlaybackActive = isActive }
            },
        ]
        self.timeObserver = self.player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.5, preferredTimescale: 600),
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.onChange?()
            }
        }
    }

    private func observe(_ item: AVPlayerItem) {
        self.itemObservations = [
            item.observe(\.status) { [weak self, weak item] _, _ in
                Task { @MainActor in
                    guard let self, let item, self.player.currentItem === item else { return }
                    if item.status == .failed {
                        self.logger.error("The stream failed: \(item.error?.localizedDescription ?? "no reason given")")
                        self.onFailure?()
                    } else {
                        self.onChange?()
                    }
                }
            },
            item.observe(\.loadedTimeRanges) { [weak self, weak item] _, _ in
                Task { @MainActor in
                    guard let self, let item, self.player.currentItem === item else { return }
                    let end = item.loadedTimeRanges.map(\.timeRangeValue.end.seconds).filter(\.isFinite).max() ?? 0
                    let start = self.liveWindow(of: item)?.start.seconds ?? 0
                    self.bufferedUntil = max(0, end - start)
                }
            },
            item.observe(\.presentationSize) { [weak self, weak item] _, _ in
                Task { @MainActor in
                    guard let self, let item, self.player.currentItem === item else { return }
                    let size = item.presentationSize
                    if size.width > 0, size.height > 0 {
                        self.aspectRatio = size.width / size.height
                    }
                }
            },
        ]
        let center = NotificationCenter.default
        self.itemNotifications = [
            center.addObserver(forName: AVPlayerItem.didPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onEnded?()
                }
            },
            center.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.onFailure?()
                }
            },
        ]
    }

    private func playbackStatusChanged() {
        self.isBuffering = self.player.timeControlStatus == .waitingToPlayAtSpecifiedRate && self.hasVideo
        self.onChange?()
    }

    // MARK: Quality

    /// The picture heights the stream offers, the tallest first.
    var availableHeights: [Int] {
        self.stream?.videoHeights ?? []
    }

    /// The tallest picture allowed, or nil while the player chooses freely.
    var heightLimit: Int? {
        self.maximumHeight
    }

    /// Caps the picture at `height`; nil lets the player pick by the connection. Kept for the
    /// videos that follow.
    func setHeightLimit(_ height: Int?) {
        self.maximumHeight = height
        if let item = self.player.currentItem {
            self.applyMaximumHeight(to: item)
        }
    }

    private func applyMaximumHeight(to item: AVPlayerItem) {
        if let height = self.maximumHeight {
            // Wide enough for any picture of that height.
            item.preferredMaximumResolution = CGSize(width: CGFloat(height) * 3, height: CGFloat(height))
        } else {
            item.preferredMaximumResolution = .zero
        }
    }

    // MARK: Captions and audio tracks

    private func loadMediaOptions(asset: AVURLAsset, item: AVPlayerItem) async {
        let legible = try? await asset.loadMediaSelectionGroup(for: .legible)
        let audible = try? await asset.loadMediaSelectionGroup(for: .audible)
        guard !Task.isCancelled, self.player.currentItem === item else { return }
        self.legibleGroup = legible
        self.audibleGroup = audible
        // Captions start off, the sound starts as the video's own track.
        if let legible {
            item.select(nil, in: legible)
        }
        if let audible, let original = audible.defaultOption ?? audible.options.first {
            item.select(original, in: audible)
        }
        self.hasLoadedMediaOptions = true
        self.onChange?()
    }

    /// Waits until the stream has said which captions and audio tracks it has.
    func waitForMediaOptions() async {
        await self.mediaOptionsTask?.value
    }

    private static func code(of option: AVMediaSelectionOption) -> String {
        option.extendedLanguageTag ?? option.locale?.identifier ?? option.displayName
    }

    private var captionOptions: [AVMediaSelectionOption] {
        var seen = Set<String>()
        return (self.legibleGroup?.options ?? []).filter { option in
            !option.hasMediaCharacteristic(.containsOnlyForcedSubtitles) && seen.insert(Self.code(of: option)).inserted
        }
    }

    var captionTracks: [YouTubeCaptionTrack] {
        self.captionOptions.map { YouTubeCaptionTrack(languageCode: Self.code(of: $0), displayName: $0.displayName) }
    }

    /// The code of the captions on screen, empty while they are off, nil while not known yet.
    var captionCode: String? {
        guard self.hasLoadedMediaOptions else { return nil }
        guard let group = self.legibleGroup,
              let selected = self.player.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
        else { return "" }
        return Self.code(of: selected)
    }

    func setCaption(code: String?) {
        guard let group = self.legibleGroup, let item = self.player.currentItem else { return }
        let option = code.flatMap { code in self.captionOptions.first { Self.code(of: $0) == code } }
        item.select(option, in: group)
        self.onChange?()
    }

    var audioTracks: [YouTubeAudioTrack] {
        guard let group = self.audibleGroup, group.options.count > 1 else { return [] }
        var seen = Set<String>()
        return group.options.compactMap { option in
            let code = Self.code(of: option)
            guard seen.insert(code).inserted else { return nil }
            return YouTubeAudioTrack(
                id: code,
                displayName: option.displayName,
                isOriginal: option == group.defaultOption,
                isAutoDubbed: false
            )
        }
    }

    var audioTrackID: String? {
        guard let group = self.audibleGroup,
              let selected = self.player.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
        else { return nil }
        return Self.code(of: selected)
    }

    func setAudioTrack(id: String) {
        guard let group = self.audibleGroup,
              let item = self.player.currentItem,
              let option = group.options.first(where: { Self.code(of: $0) == id })
        else { return }
        item.select(option, in: group)
    }

    // MARK: Picture in Picture

    /// Whether this device can float a video at all (an iPhone simulator can't).
    static var isPictureInPictureSupported: Bool {
        AVPictureInPictureController.isPictureInPictureSupported()
    }

    private func setUpPictureInPicture() {
        guard AVPictureInPictureController.isPictureInPictureSupported() else {
            self.logger.info("Picture in Picture is not supported on this device")
            return
        }
        guard let controller = AVPictureInPictureController(playerLayer: self.layerView.playerLayer) else { return }
        controller.delegate = self
        controller.canStartPictureInPictureAutomaticallyFromInline = self.startsPictureInPictureAutomatically
        self.pictureInPicture = controller
        self.playerObservations.append(
            controller.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] controller, _ in
                let isPossible = controller.isPictureInPicturePossible
                Task { @MainActor in self?.isPictureInPicturePossible = isPossible }
            }
        )
    }

    func togglePictureInPicture() {
        guard let pictureInPicture = self.pictureInPicture else { return }
        if pictureInPicture.isPictureInPictureActive {
            pictureInPicture.stopPictureInPicture()
        } else if pictureInPicture.isPictureInPicturePossible {
            pictureInPicture.startPictureInPicture()
        }
    }
}

// MARK: @preconcurrency AVPictureInPictureControllerDelegate

/// AVKit calls its delegate on the main thread.
extension NativeVideoPlayer: @preconcurrency AVPictureInPictureControllerDelegate {
    func pictureInPictureControllerWillStartPictureInPicture(_: AVPictureInPictureController) {
        self.isPictureInPictureActive = true
    }

    func pictureInPictureControllerDidStopPictureInPicture(_: AVPictureInPictureController) {
        self.isPictureInPictureActive = false
    }

    func pictureInPictureController(
        _: AVPictureInPictureController,
        failedToStartPictureInPictureWithError error: any Error
    ) {
        self.isPictureInPictureActive = false
        self.logger.error("Picture in Picture did not start: \(error.localizedDescription)")
    }

    func pictureInPictureController(
        _: AVPictureInPictureController,
        restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void
    ) {
        self.onRestoreInterface?()
        completionHandler(true)
    }
}
