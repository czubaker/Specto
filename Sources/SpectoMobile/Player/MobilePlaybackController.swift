import Foundation
import Observation
import UIKit
import WebKit

// MARK: - MobilePlaybackController

/// What actually plays a video on the iPhone and iPad: Specto's own player wherever YouTube gives
/// a stream it can open, and YouTube's web player for the rest.
///
/// `YouTubePlayerService` (shared with the Mac) drives playback through
/// `YouTubeWatchPlaybackControlling` and is told what happens through `updatePlaybackState`. On
/// the Mac the web player is the only one behind that protocol. Here this class stands behind it
/// and picks per video:
///
/// - **Own player** (`NativeVideoPlayer`): the video's HLS stream in the system's player. No ads
///   are in that stream, and the system gives Picture in Picture, sound with the screen locked,
///   AirPlay and captions. A downloaded video plays here too, from its file (`VideoDownloads`).
/// - **Web player** (`YouTubeWatchWebView`): the video's page, as on the Mac. Used when the
///   viewer turned the own player off, when YouTube gives no such stream (a video that needs the
///   account: age-restricted, members only, private; or one with many dubbed audio tracks), and
///   when the stream stops serving.
@MainActor
@Observable
final class MobilePlaybackController: YouTubeWatchPlaybackControlling {
    static let shared = MobilePlaybackController()

    enum Engine {
        case own
        case web
    }

    /// Which player has the current video.
    private(set) var engine: Engine = .own

    /// Goes up whenever the view that draws the video may have been made anew, so whoever shows
    /// the video takes hold of the new one.
    private(set) var surfaceRevision = 0

    /// The web player's video is floating in Picture in Picture.
    private(set) var isWebPictureInPictureActive = false

    /// A video YouTube told the web player's page it won't play, with YouTube's reason.
    struct Refusal: Equatable {
        let videoId: String
        let reason: String?
    }

    /// Set once YouTube has refused the current video, for the video's page to say so.
    private(set) var refusal: Refusal?

    @ObservationIgnored let own = NativeVideoPlayer.shared
    @ObservationIgnored private let web = YouTubeWatchWebView.shared

    /// The web player's page, for a call to YouTube's own player on it (`seekToLiveHead`).
    var webView: WKWebView? {
        self.web.webView
    }

    @ObservationIgnored private let resolver = YouTubeStreamResolver()
    @ObservationIgnored private weak var service: YouTubePlayerService?
    @ObservationIgnored private var webKitManager: WebKitManager?
    private(set) var usesCookieFreeDataStore = false
    @ObservationIgnored private var videoId: String?
    @ObservationIgnored private var loadTask: Task<Void, Never>?
    @ObservationIgnored private var refusalWatch: Task<Void, Never>?
    /// The video the web player's page was given in place of another, for as long as the page
    /// is still that one. Its player may still hold what YouTube said about the video before.
    @ObservationIgnored private var videoIdChangedInPage: String?
    @ObservationIgnored private var loadGeneration = 0
    /// Whether the video should be playing once it is ready.
    @ObservationIgnored private var wantsPlayback = true
    @ObservationIgnored private var volume: Double = 1
    /// Streams that already failed once for a video; the second failure goes to the web player.
    @ObservationIgnored private var retriedVideoId: String?
    /// The video whose downloaded file was opened a second time after it stopped.
    @ObservationIgnored private var fileRetriedVideoId: String?
    /// Where the downloaded file that plays was when its place was last kept.
    @ObservationIgnored private var keptFilePosition: Double = -1
    @ObservationIgnored private var hasReportedEnd = false
    /// Videos YouTube gave no stream for this session; they go straight to the web player.
    @ObservationIgnored private var videosWithoutStream = Set<String>()
    /// Set while a video is loaded that tries the own player first, whatever the settings say
    /// (`preferringOwnPlayer`).
    @ObservationIgnored private var triesOwnPlayerFirst = false
    @ObservationIgnored private let logger = DiagnosticsLogger.player

    /// How long a video waits to hear whether YouTube has a stream for the own player.
    private static let streamLookupPatience: Duration = .seconds(3)

    /// How often the page is asked whether YouTube lets it play the video it waits for.
    private static let refusalCheckInterval: Duration = .seconds(1)

    /// The web player is made ahead of the video that needs it (`warmUpWebPlayer`).
    @ObservationIgnored private var keepsWebPlayerWarm = false

    private init() {
        self.own.onChange = { [weak self] in self?.reportOwnState() }
        self.own.onEnded = { [weak self] in self?.ownPlayerEnded() }
        self.own.onFailure = { [weak self] in self?.ownPlayerFailed() }
    }

    // MARK: Loading

    func prepare(webKitManager: WebKitManager, playerService: YouTubePlayerService, usesCookieFreeDataStore: Bool) {
        self.webKitManager = webKitManager
        self.service = playerService
        // Nothing here has an end of its own to finish before the next video starts.
        playerService.queueAdvanceDelay = .zero
        self.usesCookieFreeDataStore = usesCookieFreeDataStore
        #if DEBUG
            // `-SpectoPersistentStore YES`: a signed-out test run plays in the store a signed-in
            // viewer's videos play in, to see what only happens with kept cookies.
            if UserDefaults.standard.bool(forKey: "SpectoPersistentStore") {
                self.usesCookieFreeDataStore = false
            }
        #endif
        if self.engine == .web {
            self.web.prepare(
                webKitManager: webKitManager,
                playerService: playerService,
                usesCookieFreeDataStore: self.usesCookieFreeDataStore
            )
            self.surfaceRevision += 1
        }
    }

    /// Gets the web player ready before anything plays: its view made and its process started,
    /// with no page in it, so YouTube hears nothing of it.
    ///
    /// Both used to be made when the first video asked for the web player, and the video waited
    /// for them before its page so much as began to load. Every song plays in the web player,
    /// and so does every video YouTube gives the own player no stream for.
    func warmUpWebPlayer(webKitManager: WebKitManager, playerService: YouTubePlayerService, usesCookieFreeDataStore: Bool) {
        self.keepsWebPlayerWarm = true
        // A video is on its way or playing: the players are as it needs them.
        guard self.videoId == nil, self.engine == .own else { return }
        self.prepare(webKitManager: webKitManager, playerService: playerService, usesCookieFreeDataStore: usesCookieFreeDataStore)
        self.makeSpareWebPlayer()
    }

    /// The web player's view without a page, for the next video that needs one.
    private func makeSpareWebPlayer() {
        guard self.keepsWebPlayerWarm, self.engine == .own,
              let service = self.service, let webKitManager = self.webKitManager
        else { return }
        self.web.prepare(
            webKitManager: webKitManager,
            playerService: service,
            usesCookieFreeDataStore: self.usesCookieFreeDataStore
        )
        // A web view starts its process with the first thing it is asked to do.
        self.web.webView?.evaluateJavaScript("void 0", completionHandler: nil)
    }

    /// Makes the spare again once the one in use is gone, a moment later so that it is not in
    /// the way of whatever took its place.
    private func makeSpareWebPlayerSoon() {
        guard self.keepsWebPlayerWarm else { return }
        Task {
            try? await Task.sleep(for: .seconds(1))
            guard self.web.webView == nil else { return }
            self.makeSpareWebPlayer()
        }
    }

    /// Runs `body`, in which a video that is loaded tries the own player first even when it is
    /// switched off or the video is a song: with Specto off screen, iOS doesn't let the web
    /// player start a sound, and lets the own player do it now and then. A video YouTube has
    /// no stream for goes to the web player as ever.
    func preferringOwnPlayer(_ body: () -> Void) {
        self.triesOwnPlayerFirst = true
        defer { self.triesOwnPlayerFirst = false }
        body()
    }

    func loadVideo(videoId: String) {
        // The same video, already here: nothing to load.
        if videoId == self.videoId, self.loadTask != nil || self.own.stream?.videoId == videoId {
            return
        }
        if videoId == self.videoId, self.engine == .web {
            self.web.loadVideo(videoId: videoId)
            return
        }
        self.start(videoId: videoId, resumeAt: nil)
    }

    func reloadVideo(videoId: String, resumeAt seconds: Double?) {
        self.start(videoId: videoId, resumeAt: seconds, isReload: true)
    }

    /// - Parameter isReload: the video may already be loaded and must be loaded again.
    private func start(videoId: String, resumeAt: Double?, isReload: Bool = false) {
        self.loadTask?.cancel()
        self.loadTask = nil
        self.forgetRefusal()
        self.loadGeneration += 1
        self.videoId = videoId
        self.wantsPlayback = true
        self.hasReportedEnd = false
        if self.retriedVideoId != videoId {
            self.retriedVideoId = nil
        }
        if self.fileRetriedVideoId != videoId {
            self.fileRetriedVideoId = nil
        }

        // A downloaded video plays from its file, with or without a connection, whichever
        // player the settings name. A file that fails twice is not tried again
        // (`ownPlayerFailed`) until the player has been closed.
        if self.retriedVideoId != videoId, let local = VideoDownloads.shared.localStream(for: videoId) {
            self.logger.info("Own player: playing the downloaded file")
            self.switchToOwnPlayer()
            self.service?.extendPlaybackLoading()
            self.own.setVolume(self.volume)
            self.keptFilePosition = -1
            // Opened again, it goes on from where it was left.
            let startAt = resumeAt ?? VideoDownloads.shared.resumePosition(for: videoId)
            self.own.load(local, startAt: startAt, plays: self.wantsPlayback)
            return
        }

        // A song goes straight to the web player. Next to none has a stream for the own player,
        // asking would cost every song a wait, and with the web player's page kept, the next
        // song is only another video for a player that is already running.
        let triesOwnPlayer = self.triesOwnPlayerFirst || SettingsManager.shared.usesOwnPlayer && !MusicPlayback.isSong(videoId)
        guard triesOwnPlayer, !self.videosWithoutStream.contains(videoId) else {
            self.startWeb(videoId: videoId, resumeAt: resumeAt, isReload: isReload)
            return
        }

        // While YouTube is asked for a stream, the web player keeps its page: most videos have
        // no stream and go on in it, and a page made anew costs seconds. Its video stops, and
        // what the page still says about it is not the new video's (`videoIdsBeingLeftInPage`).
        if self.engine == .web, let leaving = self.web.currentVideoId, leaving != videoId {
            self.service?.videoIdsBeingLeftInPage.insert(leaving)
            self.web.silenceVideoBeingReplaced()
        } else {
            self.switchToOwnPlayer()
            self.own.unload()
        }
        let generation = self.loadGeneration
        let language = SettingsManager.shared.contentLanguage.apiLanguageCode
        // Most videos have no stream, and asking must not hold them up: an answer that takes
        // longer than this goes to the web player.
        Task { [weak self] in
            try? await Task.sleep(for: Self.streamLookupPatience)
            guard let self, self.loadGeneration == generation, self.loadTask != nil else { return }
            self.logger.info("Own player: no answer about a stream in time; using YouTube's web player")
            self.loadTask?.cancel()
            self.loadTask = nil
            self.startWeb(videoId: videoId, resumeAt: resumeAt, isReload: isReload)
        }
        self.loadTask = Task { [weak self, resolver] in
            let result: Result<YouTubeDirectStream, any Error>
            do {
                result = try await .success(resolver.resolve(videoId: videoId, language: language))
            } catch {
                result = .failure(error)
            }
            guard let self, !Task.isCancelled, self.loadGeneration == generation else { return }
            self.loadTask = nil
            switch result {
            case let .success(stream):
                self.logger.info("Own player: stream found, \(stream.videoHeights.count) picture sizes")
                self.switchToOwnPlayer()
                // The player has the video only now: the time to start it counts from here.
                self.service?.extendPlaybackLoading()
                self.own.setVolume(self.volume)
                self.own.load(stream, startAt: resumeAt, plays: self.wantsPlayback)
            case let .failure(error):
                self.logger.info("Own player: no stream (\(String(describing: error))); using YouTube's web player")
                if error is YouTubeDirectStreamError {
                    self.videosWithoutStream.insert(videoId)
                }
                self.startWeb(videoId: videoId, resumeAt: resumeAt, isReload: isReload)
            }
        }
    }

    private func switchToOwnPlayer() {
        guard self.engine != .own else { return }
        self.service?.videoIdsBeingLeftInPage = []
        self.web.tearDown()
        self.engine = .own
        self.surfaceRevision += 1
        self.makeSpareWebPlayerSoon()
    }

    private func startWeb(videoId: String, resumeAt: Double?, isReload: Bool = false) {
        guard let service = self.service, let webKitManager = self.webKitManager else { return }
        // The page gets the video only now. Looking for a stream took some of the time the
        // service gives a video to start, and the page must not pay for that.
        service.extendPlaybackLoading()
        self.isWebPictureInPictureActive = false
        self.own.unload()
        NowPlayingPublisher.shared.deactivate()
        let wasWeb = self.engine == .web
        self.engine = .web
        self.web.prepare(
            webKitManager: webKitManager,
            playerService: service,
            usesCookieFreeDataStore: self.usesCookieFreeDataStore
        )
        self.web.setVolume(self.volume)
        if !wasWeb {
            self.surfaceRevision += 1
        }
        self.watchForRefusal(of: videoId)
        // Another video for a page that is already playing one: its player takes it as it is.
        if wasWeb, !isReload, resumeAt == nil, self.wantsPlayback,
           let leaving = self.web.currentVideoId, leaving != videoId, self.web.canChangeVideoInPage
        {
            self.changeWebVideoInPage(to: videoId, leaving: leaving, service: service)
            return
        }
        service.videoIdsBeingLeftInPage = []
        self.videoIdChangedInPage = nil
        // The web player skips a plain load of the video it already has.
        if isReload || resumeAt != nil {
            self.web.reloadVideo(videoId: videoId, resumeAt: resumeAt)
        } else {
            self.web.loadVideo(videoId: videoId)
        }
        if !self.wantsPlayback {
            self.web.pause()
        }
    }

    /// How long the page has to start a video it was given in place before the video gets a
    /// page of its own after all.
    private static let inPageChangePatience: Duration = .seconds(5)

    /// The next video without a new page (`YouTubeWatchWebView.changeVideoInPage`): what makes
    /// one song follow another without the wait for YouTube's page to load and start again.
    private func changeWebVideoInPage(to videoId: String, leaving: String, service: YouTubePlayerService) {
        let generation = self.loadGeneration
        service.videoIdsBeingLeftInPage.insert(leaving)
        self.videoIdChangedInPage = videoId
        let loadsOwnPage: () -> Void = { [weak self] in
            guard let self, self.loadGeneration == generation, self.videoId == videoId, self.engine == .web else { return }
            self.logger.info("Web player: the page did not take the next video; loading its own page")
            service.videoIdsBeingLeftInPage = []
            self.videoIdChangedInPage = nil
            // A whole page is still to load, after the wait for the old one to change its video.
            service.extendPlaybackLoading()
            self.web.reloadVideo(videoId: videoId, resumeAt: nil)
        }
        self.web.changeVideoInPage(to: videoId) { changed in
            if !changed {
                loadsOwnPage()
            }
        }
        Task {
            try? await Task.sleep(for: Self.inPageChangePatience)
            // Still waiting for the first of the video: the page kept to what it had.
            if service.isPlaybackLoading, service.currentVideo?.videoId == videoId {
                loadsOwnPage()
            }
        }
    }

    /// Asks the page, while its video is waited for, whether YouTube lets it play the video.
    ///
    /// YouTube tells the page that with the video. When the answer is no (a video for a
    /// channel's members, a private one, one that waits for an age check), the page shows
    /// YouTube's message and never starts: the wait would run out, and Play would only start
    /// it again. A refusal ends the wait at once instead, and `refusal` has YouTube's reason
    /// for the video's page to show.
    private func watchForRefusal(of videoId: String) {
        self.refusalWatch?.cancel()
        let generation = self.loadGeneration
        self.refusalWatch = Task { [weak self] in
            while true {
                try? await Task.sleep(for: Self.refusalCheckInterval)
                guard let self, self.isWaitingForWebVideo(videoId, generation: generation) else { return }
                // On a page that had another video, only an answer that names this one counts.
                let playability = await self.web.playability(
                    of: videoId,
                    matchesByPlayerData: self.videoIdChangedInPage != videoId
                )
                guard let playability else { continue }
                guard !playability.isPlayable, self.isWaitingForWebVideo(videoId, generation: generation) else { return }
                self.logger.info("Web player: YouTube won't play the video (\(playability.status, privacy: .public))")
                self.refusal = Refusal(videoId: videoId, reason: playability.reason)
                // Paused, with Play (and the notice's Try Again) loading the page afresh.
                self.service?.handleWebNavigationFailure()
                return
            }
        }
    }

    /// Whether the load numbered `generation` is still the web player's, and still waited for.
    private func isWaitingForWebVideo(_ videoId: String, generation: Int) -> Bool {
        guard !Task.isCancelled, self.loadGeneration == generation, self.engine == .web,
              let service = self.service
        else { return false }
        return service.isPlaybackLoading && service.currentVideo?.videoId == videoId
    }

    private func forgetRefusal() {
        self.refusalWatch?.cancel()
        self.refusalWatch = nil
        self.refusal = nil
    }

    @discardableResult
    func cancelPendingLoad() -> Bool {
        // A stream that is still being looked for stays wanted; `pause` only makes it open paused.
        self.engine == .web ? self.web.cancelPendingLoad() : false
    }

    func tearDown() {
        self.loadTask?.cancel()
        self.loadTask = nil
        self.forgetRefusal()
        self.videoIdChangedInPage = nil
        self.loadGeneration += 1
        self.videoId = nil
        // Opened again, a video gets its file and its stream tried anew.
        self.retriedVideoId = nil
        self.fileRetriedVideoId = nil
        self.service?.videoIdsBeingLeftInPage = []
        self.own.unload()
        NowPlayingPublisher.shared.deactivate()
        if self.engine == .web {
            self.web.tearDown()
            self.engine = .own
            self.makeSpareWebPlayerSoon()
        }
    }

    // MARK: Transport

    func play() {
        self.wantsPlayback = true
        guard self.engine == .own else {
            self.web.play()
            return
        }
        if self.hasReportedEnd {
            // Play after the end starts over.
            self.hasReportedEnd = false
            Task {
                await self.own.seek(to: 0)
                self.own.play()
            }
        } else {
            self.own.play()
        }
    }

    /// A short plays again in its feed, and the music player goes round, if asked to, before the
    /// queue or Autoplay follow what ended.
    func takesOverAfterFinish(of videoId: String) -> Bool {
        guard let service = self.service else { return false }
        return ShortsFeedPlayback.shared.repeatAfterFinish(of: videoId, player: service)
            || MusicPlayback.repeatAfterFinish(of: videoId, player: service)
    }

    /// Next in the Shorts feed is the feed's next short, and at the end of a list that repeats
    /// it is the list's first song, wherever Next was pressed: on the page, on the lock screen,
    /// on headphones.
    func takesOverSkipForward() -> Bool {
        guard let service = self.service else { return false }
        return ShortsFeedPlayback.shared.skipForward(service) || MusicPlayback.skipToListStart(service)
    }

    func pause() {
        self.wantsPlayback = false
        guard self.engine == .own else {
            self.web.pause()
            return
        }
        self.own.pause()
    }

    func seek(to time: Double) {
        guard self.engine == .own else {
            self.web.seek(to: time)
            return
        }
        self.seekOwnPlayer(to: time)
    }

    func seekWithRecovery(to seconds: Double) {
        guard self.engine == .own else {
            self.web.seekWithRecovery(to: seconds)
            return
        }
        self.seekOwnPlayer(to: seconds)
    }

    private func seekOwnPlayer(to seconds: Double) {
        let videoId = self.videoId
        self.hasReportedEnd = false
        Task {
            await self.own.seek(to: seconds)
            guard self.videoId == videoId else { return }
            // Tell the service its seek landed, as the page's script does.
            self.reportOwnState(appliedSeek: seconds)
        }
    }

    func cancelPendingRecoverySeek() {
        if self.engine == .web {
            self.web.cancelPendingRecoverySeek()
        }
    }

    func markCurrentPlaybackOccurrenceEnded() {
        if self.engine == .web {
            self.web.markCurrentPlaybackOccurrenceEnded()
        } else {
            self.hasReportedEnd = true
        }
    }

    func setVolume(_ volume: Double) {
        self.volume = volume
        self.own.setVolume(volume)
        if self.engine == .web {
            self.web.setVolume(volume)
        }
    }

    func showAirPlayPicker(at screenPoint: CGPoint?) {
        // The own player's AirPlay button is the system's own (`AirPlayButton`).
        if self.engine == .web {
            self.web.showAirPlayPicker(at: screenPoint)
        }
    }

    // MARK: Picture in Picture and holding for double speed

    /// Whether the video is floating in Picture in Picture, in either player.
    var isPictureInPictureActive: Bool {
        self.engine == .own ? self.own.isPictureInPictureActive : self.isWebPictureInPictureActive
    }

    /// Whether the current player can float its video. The web player can wherever the device
    /// can; the page is asked when the button is pressed.
    var canUsePictureInPicture: Bool {
        self.engine == .own
            ? self.own.isPictureInPicturePossible || self.own.isPictureInPictureActive
            : NativeVideoPlayer.isPictureInPictureSupported
    }

    func togglePictureInPicture() {
        guard self.engine == .web else {
            self.own.togglePictureInPicture()
            return
        }
        guard let webView = self.web.webView else { return }
        // WebKit's own Picture in Picture for the page's video element.
        webView.evaluateJavaScript(Self.webPictureInPictureScript) { [weak self] result, _ in
            Task { @MainActor in
                self?.isWebPictureInPictureActive = (result as? String) == "picture-in-picture"
            }
        }
    }

    /// Asks the page whether its video still floats: it can be closed from the floating window.
    func refreshWebPictureInPictureState() {
        guard self.engine == .web, self.isWebPictureInPictureActive, let webView = self.web.webView else { return }
        webView.evaluateJavaScript(
            "(document.querySelector('video.html5-main-video') || document.querySelector('video'))?.webkitPresentationMode || 'inline'"
        ) { [weak self] result, _ in
            Task { @MainActor in
                self?.isWebPictureInPictureActive = (result as? String) == "picture-in-picture"
            }
        }
    }

    private static let webPictureInPictureScript = """
    (function() {
        const video = document.querySelector('video.html5-main-video') || document.querySelector('video');
        if (!video || !video.webkitSetPresentationMode) { return 'unsupported'; }
        const target = video.webkitPresentationMode === 'picture-in-picture' ? 'inline' : 'picture-in-picture';
        if (target !== 'inline' && !video.webkitSupportsPresentationMode('picture-in-picture')) { return 'unsupported'; }
        video.webkitSetPresentationMode(target);
        return target;
    })();
    """

    /// Plays at double speed while the video is held down.
    func setBoosting(_ boosting: Bool) {
        guard self.engine == .web else {
            self.own.setBoosting(boosting)
            return
        }
        self.web.setPlaybackRate(boosting ? max(2, self.own.currentRate) : self.own.currentRate)
    }

    // MARK: Captions, quality, audio, speed

    func availableCaptionTracks() async -> [YouTubeCaptionTrack] {
        guard self.engine == .own else { return await self.web.availableCaptionTracks() }
        await self.loadTask?.value
        await self.own.waitForMediaOptions()
        return self.own.captionTracks
    }

    func currentCaptionLanguageCode() async -> String? {
        guard self.engine == .own else { return await self.web.currentCaptionLanguageCode() }
        return self.own.captionCode.flatMap { $0.isEmpty ? nil : $0 }
    }

    func setCaptionTrack(languageCode: String?) {
        guard self.engine == .own else {
            self.web.setCaptionTrack(languageCode: languageCode)
            return
        }
        self.own.setCaption(code: languageCode)
    }

    func availableQualityLevels() async -> [String] {
        guard self.engine == .own else { return await self.web.availableQualityLevels() }
        return self.own.availableHeights.compactMap(Self.qualityLevel(forHeight:))
    }

    func currentQualityLevel() async -> String? {
        guard self.engine == .own else { return await self.web.currentQualityLevel() }
        return self.own.heightLimit.flatMap(Self.qualityLevel(forHeight:)) ?? "auto"
    }

    func setQualityLevel(_ level: String) {
        guard self.engine == .own else {
            self.web.setQualityLevel(level)
            return
        }
        self.own.setHeightLimit(Self.height(forQualityLevel: level))
    }

    func availableAudioTracks() async -> [YouTubeAudioTrack] {
        guard self.engine == .own else { return await self.web.availableAudioTracks() }
        await self.own.waitForMediaOptions()
        return self.own.audioTracks
    }

    func currentAudioTrackID() async -> String? {
        guard self.engine == .own else { return await self.web.currentAudioTrackID() }
        return self.own.audioTrackID
    }

    func setAudioTrack(id: String) {
        guard self.engine == .own else {
            self.web.setAudioTrack(id: id)
            return
        }
        self.own.setAudioTrack(id: id)
    }

    func availablePlaybackRates() async -> [Double] {
        guard self.engine == .own else { return await self.web.availablePlaybackRates() }
        return YouTubePlaybackRate.fallbackRates
    }

    func currentPlaybackRate() async -> Double? {
        guard self.engine == .own else { return await self.web.currentPlaybackRate() }
        return self.own.currentRate
    }

    func setPlaybackRate(_ rate: Double) {
        self.own.setRate(rate)
        if self.engine == .web {
            self.web.setPlaybackRate(rate)
        }
    }

    func storyboardSpec(expectedVideoId: String?) async -> String? {
        guard self.engine == .own else { return await self.web.storyboardSpec(expectedVideoId: expectedVideoId) }
        await self.loadTask?.value
        guard let stream = self.own.stream, expectedVideoId == nil || expectedVideoId == stream.videoId else { return nil }
        return stream.storyboardSpec
    }

    /// YouTube's names for picture heights, which the service and the menus speak.
    private static let qualityLevels: [(height: Int, level: String)] = [
        (4320, "highres"), (2880, "hd2880"), (2160, "hd2160"), (1440, "hd1440"), (1080, "hd1080"),
        (720, "hd720"), (480, "large"), (360, "medium"), (240, "small"), (144, "tiny"),
    ]

    static func qualityLevel(forHeight height: Int) -> String? {
        self.qualityLevels.first { $0.height == height }?.level
    }

    static func height(forQualityLevel level: String) -> Int? {
        self.qualityLevels.first { $0.level == level }?.height
    }

    // MARK: Reporting the own player to the service

    private func reportOwnState(appliedSeek: Double? = nil) {
        guard self.engine == .own, let service = self.service, let videoId = self.videoId, self.own.stream?.videoId == videoId else {
            return
        }
        let snapshot = self.own.snapshot
        var update = YouTubePlayerService.PlaybackUpdate(
            isPlaying: snapshot.isPlaying && !self.hasReportedEnd,
            progress: snapshot.progress,
            duration: snapshot.duration
        )
        update.hasReadyMedia = snapshot.isReady
        update.videoId = videoId
        update.boundVideoId = videoId
        update.title = self.own.stream?.title
        update.isLive = snapshot.isLive
        update.isLiveDvr = snapshot.isLiveDvr
        update.captionTrack = self.own.captionCode
        update.eventIssuedAtMilliseconds = Date().timeIntervalSince1970 * 1000
        if let appliedSeek {
            update.didApplyPendingSeek = true
            update.pendingSeekTarget = appliedSeek
            update.pendingSeekVideoId = videoId
        }
        service.updatePlaybackState(update)
        self.publishNowPlaying(service: service, snapshot: snapshot)
        self.keepFilePosition(videoId: videoId, snapshot: snapshot)
    }

    /// Keeps where a downloaded video is, every few seconds and when it pauses, for the next
    /// time it is opened.
    private func keepFilePosition(videoId: String, snapshot: NativeVideoPlayer.Snapshot) {
        guard self.own.stream?.manifestURL.isFileURL == true, snapshot.isReady, snapshot.duration > 0 else { return }
        let moved = abs(snapshot.progress - self.keptFilePosition)
        guard moved >= 5 || (!snapshot.isPlaying && moved > 0) else { return }
        self.keptFilePosition = snapshot.progress
        VideoDownloads.shared.notePosition(snapshot.progress, of: videoId, duration: snapshot.duration)
    }

    private func ownPlayerEnded() {
        guard self.engine == .own, let service = self.service, let videoId = self.videoId, !self.hasReportedEnd else { return }
        self.hasReportedEnd = true
        self.wantsPlayback = false
        service.handleVideoEnded(videoId: videoId, eventIssuedAtMilliseconds: Date().timeIntervalSince1970 * 1000)
    }

    /// The stream stopped serving. Its links expire after some hours, so the first failure asks
    /// for a new stream and goes on from the same place; a second one hands the video to the web
    /// player.
    private func ownPlayerFailed() {
        guard self.engine == .own, let videoId = self.videoId else { return }
        let position = self.own.snapshot.progress
        let resumeAt = position > 1 ? position : nil
        // A downloaded file that stopped (the system's media services starting again, say) is
        // opened once more where it was, before the video is asked of YouTube.
        if self.own.stream?.manifestURL.isFileURL == true, self.fileRetriedVideoId != videoId {
            self.logger.error("Own player: the downloaded file stopped; opening it again")
            self.fileRetriedVideoId = videoId
            let wantsPlayback = self.wantsPlayback
            self.start(videoId: videoId, resumeAt: resumeAt, isReload: true)
            self.wantsPlayback = wantsPlayback
            return
        }
        if self.retriedVideoId == videoId {
            self.logger.error("Own player: the stream failed again; using YouTube's web player")
            self.videosWithoutStream.insert(videoId)
            self.loadGeneration += 1
            self.startWeb(videoId: videoId, resumeAt: resumeAt, isReload: true)
        } else {
            self.retriedVideoId = videoId
            let wantsPlayback = self.wantsPlayback
            self.start(videoId: videoId, resumeAt: resumeAt, isReload: true)
            self.wantsPlayback = wantsPlayback
        }
    }

    // MARK: Lock screen and Control Center

    private func publishNowPlaying(service: YouTubePlayerService, snapshot: NativeVideoPlayer.Snapshot) {
        guard let video = service.currentVideo else { return }
        let publisher = NowPlayingPublisher.shared
        if !publisher.isActive {
            publisher.activate(NowPlayingPublisher.Handlers(
                play: { [weak service] in service?.resume() },
                pause: { [weak service] in service?.pause() },
                toggle: { [weak service] in service?.playPause() },
                seek: { [weak service] in service?.seek(to: $0) },
                skip: { [weak service] seconds in
                    if seconds >= 0 {
                        service?.seekForward(by: seconds)
                    } else {
                        service?.seekBackward(by: -seconds)
                    }
                },
                next: { [weak service] in
                    Task { await service?.skipForward() }
                },
                previous: { [weak service] in service?.skipBackward() }
            ))
        }
        publisher.update(NowPlayingPublisher.Content(
            title: video.title,
            artist: service.currentChannel?.name ?? video.channelName,
            artworkURL: video.thumbnailURL,
            duration: snapshot.isLive ? nil : snapshot.duration,
            elapsed: snapshot.progress,
            rate: snapshot.isPlaying ? self.own.currentRate : 0
        ))
    }
}

// MARK: - Freed Pages

/// The Mac frees a paused player's page while the other player plays (ADR-0074). Nothing here
/// does: the iPhone and iPad have one player at a time, so the page is never offered for freeing.
extension MobilePlaybackController {
    var hasLoadedPage: Bool {
        false
    }

    var isSurfaceOnScreen: Bool {
        true
    }

    func reloadVideoSilently(videoId: String, resumeAt seconds: Double?) {
        self.reloadVideo(videoId: videoId, resumeAt: seconds)
    }
}
