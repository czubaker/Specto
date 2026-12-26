// swiftlint:disable file_length
#if os(macOS)
    import AppKit
#endif
import Foundation
import Observation

// MARK: - YouTubePlaybackOccurrence

struct YouTubePlaybackOccurrence: Hashable {
    let documentGeneration: UInt64
    let mediaGeneration: UInt64
}

// MARK: - YouTubeWatchPlaybackControlling

/// Playback command surface backing `YouTubePlayerService`.
/// The real implementation is `YouTubeWatchWebView`; tests inject a recorder.
@MainActor
protocol YouTubeWatchPlaybackControlling: AnyObject {
    func prepare(webKitManager: WebKitManager, playerService: YouTubePlayerService, usesCookieFreeDataStore: Bool)
    func loadVideo(videoId: String)
    func reloadVideo(videoId: String, resumeAt seconds: Double?)
    @discardableResult
    func cancelPendingLoad() -> Bool
    func play()
    func pause()
    func seek(to time: Double)
    func seekWithRecovery(to seconds: Double)
    func cancelPendingRecoverySeek()
    /// Jumps a live stream to its head by YouTube's own call, and says whether the page had
    /// one. The Mac's player bar asks; the iPhone and iPad app goes to its own two players
    /// (`YouTubePlayerService+LiveHead.swift` there).
    func seekToLiveHead() async -> Bool
    func markCurrentPlaybackOccurrenceEnded()
    func setVolume(_ volume: Double)
    func showAirPlayPicker(at screenPoint: CGPoint?)
    func availableCaptionTracks() async -> [YouTubeCaptionTrack]
    func currentCaptionLanguageCode() async -> String?
    func setCaptionTrack(languageCode: String?)
    func availableQualityLevels() async -> [String]
    func currentQualityLevel() async -> String?
    func setQualityLevel(_ level: String)
    func availableAudioTracks() async -> [YouTubeAudioTrack]
    func currentAudioTrackID() async -> String?
    func setAudioTrack(id: String)
    func availablePlaybackRates() async -> [Double]
    func currentPlaybackRate() async -> Double?
    func setPlaybackRate(_ rate: Double)
    func storyboardSpec(expectedVideoId: String?) async -> String?
    func tearDown()

    /// Loads the video again at `seconds` in a page that starts silent, for
    /// showing a paused video whose page was freed (ADR-0074). The service
    /// pauses it as it starts; ``setVolume(_:)`` makes it audible again.
    func reloadVideoSilently(videoId: String, resumeAt seconds: Double?)

    /// Whether a watch page is loaded.
    var hasLoadedPage: Bool { get }

    /// Whether the video surface is in a window on screen.
    var isSurfaceOnScreen: Bool { get }

    /// Asked when a video has played to its end, before the queue or Autoplay say what
    /// follows (`playQueueAfterFinish`); returns whether it has taken that over. The iPhone's
    /// music player repeats a song or a list with it.
    func takesOverAfterFinish(of videoId: String) -> Bool
    /// Asked on Next when nothing is queued, before a related video is looked for
    /// (`advanceToQueuedVideo`); returns whether it has played something. At the end of a
    /// list that repeats, the iPhone's music player plays the list's first song.
    func takesOverSkipForward() -> Bool
}

extension YouTubeWatchPlaybackControlling {
    func seekToLiveHead() async -> Bool {
        false
    }

    func takesOverAfterFinish(of _: String) -> Bool {
        false
    }

    func takesOverSkipForward() -> Bool {
        false
    }
}

// MARK: - YouTubeWatchWebView + YouTubeWatchPlaybackControlling

extension YouTubeWatchWebView: YouTubeWatchPlaybackControlling {
    func prepare(webKitManager: WebKitManager, playerService: YouTubePlayerService, usesCookieFreeDataStore: Bool) {
        _ = self.getWebView(
            webKitManager: webKitManager,
            playerService: playerService,
            usesCookieFreeDataStore: usesCookieFreeDataStore
        )
    }

    var hasLoadedPage: Bool {
        self.webView != nil
    }

    var isSurfaceOnScreen: Bool {
        #if os(macOS)
            self.webView?.window?.isVisible == true
        #else
            self.webView?.window?.isHidden == false
        #endif
    }

    #if os(macOS)
        /// A short that ends in the Shorts pager plays again (ADR-0084).
        func takesOverAfterFinish(of videoId: String) -> Bool {
            guard let player = self.coordinator?.playerService else { return false }
            return ShortsFeedPlayback.shared.repeatAfterFinish(of: videoId, player: player)
        }

        /// Next in the Shorts pager is the pager's next short.
        func takesOverSkipForward() -> Bool {
            guard let player = self.coordinator?.playerService else { return false }
            return ShortsFeedPlayback.shared.skipForward(player)
        }
    #endif
}

// MARK: - YouTubePlayerService

/// Playback state and control for regular YouTube videos.
///
/// Parallel to `PlayerService` (music) — that service is untouched. The
/// actual playback happens in `YouTubeWatchWebView`; this service owns the
/// observable state, command surface, and the docked/floating placement of
/// the extracted video surface.
@MainActor
@Observable
final class YouTubePlayerService {
    // MARK: - State

    /// The video currently loaded for playback (nil when playback is closed).
    private(set) var currentVideo: YouTubeVideo?

    /// Monotonic generation bumped by EVERY change to what/how-much was watched:
    /// a video starting (`play`), a skip to another (`advance`), a finish
    /// (`handleVideoEnded`), the page drifting to a different video
    /// (`updatePlaybackState`), and `stop()` tearing down a video that had
    /// accrued progress. It is a pure SIGNAL — set-only here, never consumed by
    /// readers. Home keeps its OWN watermark of the last generation it reflected
    /// and rebuilds Continue Watching whenever this is ahead of that watermark.
    ///
    /// Deliberately over-signals: a redundant rebuild is cheap and correct, while
    /// a missed signal leaves the rail stale. This inverts the old fragile model
    /// (multiple counters, eagerly consumed at the wrong moment) where every new
    /// watch path needed a matching "remember to bump / don't consume early" fix.
    private(set) var watchActivityGeneration = 0

    /// Like `watchActivityGeneration` but bumped only when a watch CONCLUDES with
    /// progress to reflect — a skip (`advance`), finish (`handleVideoEnded`),
    /// drift (`updatePlaybackState`), or `stop()` of a video with accrued
    /// progress — NOT on a bare `play` start. The Home-root observer (which fires
    /// without any navigation, e.g. a floating video finishing while the user
    /// sits on Home) keys on THIS so a bare start, which has no new resume state
    /// yet, can't trigger a premature rebuild that advances the watermark and
    /// then swallows the real progress. The value passed to the view model is
    /// still `watchActivityGeneration`; this only decides *when* that observer
    /// fires. (Navigation-return observers use `watchActivityGeneration` directly:
    /// by the time the user navigates back, progress has accrued.)
    private(set) var watchConclusionGeneration = 0

    /// True once the current video has already signalled its conclusion (a
    /// natural finish via `handleVideoEnded`). It prevents `stop()` — which often
    /// follows a finish when the user closes the floating window — from
    /// re-signalling the same already-finished video as a fresh partial-watch
    /// conclusion (a double bump that would cancel/restart the refresh the finish
    /// just scheduled). Reset whenever a new video becomes current.
    private var currentWatchConcluded = false

    /// Document/media occurrence currently represented by bridge state. This is
    /// finer-grained than `currentWatchConcluded`: same-document replay can start
    /// a new occurrence for the same video before an older ended task executes.
    @ObservationIgnored private(set) var currentPlaybackOccurrence: YouTubePlaybackOccurrence?
    @ObservationIgnored private var lastEndedPlaybackOccurrence: YouTubePlaybackOccurrence?
    @ObservationIgnored private var lastResumeIssuedAtMilliseconds: Double?
    @ObservationIgnored private var isAutoplayTransitionPending = false
    @ObservationIgnored private var shouldRecoverAutoplayTransitionOnResume = false
    @ObservationIgnored private var autoplayRecoveryRequestGeneration: UInt64 = 0

    /// Whether the video is currently playing.
    private(set) var isPlaying = false

    /// The page has reported ready media in a paused state. This distinguishes a
    /// settled autoplay failure from the pre-media loading gap.
    @ObservationIgnored private var hasObservedPausedMedia = false

    private enum DesiredPlaybackIntent: Equatable {
        case playing
        case paused
    }

    /// The single authoritative play/pause intent. Observer pauses can be
    /// transient while a requested document loads, so only explicit terminal
    /// actions clear this; an accepted playing update restores it for autoplay.
    @ObservationIgnored private var desiredPlaybackIntent: DesiredPlaybackIntent = .paused

    /// Rejects remote-command callbacks captured before a newer native video action.
    @ObservationIgnored var youtubePlaybackIntentIssuedAtMilliseconds: Double = 0
    @ObservationIgnored var youtubeRemoteCommandIntentIssuedAtMilliseconds: Double?
    @ObservationIgnored var youtubePlaybackIntentGeneration: UInt64 = 0

    /// Explicit native pause dominates late playing samples until the next native
    /// resume/new-watch intent. Natural end is intentionally separate so genuine
    /// same-document autoplay can still become authoritative.
    @ObservationIgnored private var isExplicitPauseIntentActive = false {
        didSet {
            if self.isExplicitPauseIntentActive {
                self.explicitPauseIntentActivatedAtMilliseconds = Date().timeIntervalSince1970 * 1000
            }
        }
    }

    /// When an explicit pause last took hold, including holds that issue no
    /// pause command (a deferred reload, teardown). Page input from before it
    /// can't lift it.
    @ObservationIgnored private var explicitPauseIntentActivatedAtMilliseconds: Double = 0
    @ObservationIgnored private var isAwaitingResumeConfirmation = false

    private struct ExplicitStartTarget {
        let videoId: String
        let seconds: Double
    }

    private struct PendingUserSeekTarget {
        let videoId: String
        let seconds: Double
    }

    /// An explicit `play(startAt:)` target remains available to native recovery
    /// until real content reports an authoritative position.
    @ObservationIgnored private var pendingExplicitStartTarget: ExplicitStartTarget?

    /// A direct user seek stays authoritative until the bridge acknowledges the
    /// exact target, including across identity or process reloads.
    @ObservationIgnored private var pendingUserSeekTarget: PendingUserSeekTarget?

    /// A paused video does not need an immediate identity-switch reload, because
    /// there is no active playback to re-attribute. Defer the reload until the
    /// user explicitly resumes so loading YouTube's autoplaying watch page cannot
    /// create watch activity for content the user left paused.
    var pendingPausedIdentityReloadVideoId: String?
    var pendingPausedIdentityReloadResumeAt: Double?
    var userUpdatedPendingPausedIdentityReloadSeek = false
    private var isIdentityReloadInFlight = false
    private var pausedIdentityReloadAwaitingFirstUpdate = false

    /// Whether the paused video's watch page was freed while music played
    /// (ADR-0074). The video stays paused where it was; play, or showing
    /// the video again, loads its page back.
    private(set) var isPageUnloaded = false

    /// Whether the page now loaded shows a freed video again, silent until
    /// the user plays it (ADR-0074).
    @ObservationIgnored private var isPageSilencedUntilResume = false

    /// The position a freed video shown again keeps on the seek bar until
    /// its new page gets there (ADR-0074).
    @ObservationIgnored private var restoredPageTarget: PendingUserSeekTarget?

    /// Current position in seconds.
    var progress: Double = 0

    /// Last observed playback position from genuine CONTENT (not an ad). Used as
    /// the resume target for an identity-switch reload so a switch during a
    /// preroll/midroll ad doesn't resume the content near 0 (the ad element's
    /// time).
    var lastNonAdContentProgress: Double = 0
    private var lastNonAdContentVideoId: String?

    /// Video length in seconds.
    private(set) var duration: Double = 0 {
        didSet {
            self.isDurationKnown = self.duration > 0
        }
    }

    /// Whether `duration` is known. A live stream's length grows every second, so a
    /// view that only asks this must not read the length itself.
    private(set) var isDurationKnown = false

    /// Last requested relative-seek target used to coalesce rapid repeated
    /// button presses while bridge state updates lag behind WebView commands.
    @ObservationIgnored var lastRelativeSeekTarget: Double?
    @ObservationIgnored var lastRelativeSeekIssuedAt: ContinuousClock.Instant?
    @ObservationIgnored var lastRelativeSeekVideoId: String?

    /// Whether an ad is currently showing on the watch page.
    private(set) var isShowingAd = false

    /// Whether the current video is waiting for the WebView to report playable media.
    private(set) var isPlaybackLoading = false

    /// Runtime liveness from the active media element. This covers videos whose
    /// feed model is incomplete, including URL launches and SPA drift.
    @ObservationIgnored var currentMediaIsLive = false

    /// Whether the live stream playing can be rewound (DVR): the bar scrubs
    /// and skips within its seekable window then.
    private(set) var isLiveSeekable = false

    @ObservationIgnored private var playbackLoadingTimeoutTask: Task<Void, Never>?
    @ObservationIgnored private var playbackLoadingGeneration: UInt64 = 0
    @ObservationIgnored private var playbackLoadingWait = PlaybackLoadingWait()

    /// Playback volume (0...1).
    var volume: Double = 1.0 {
        didSet {
            // A silent page (ADR-0074) takes the level when it's played.
            guard oldValue != self.volume, !self.isPageSilencedUntilResume else { return }
            self.playbackController.setVolume(self.volume)
        }
    }

    /// Where the extracted video surface currently lives.
    enum SurfaceLocation: Equatable {
        case none
        case inline
        case floating
        /// The YouTube player bar's leading slot, after the user left the
        /// watch page of a playing video (ADR-0073).
        case playerBar
    }

    /// Current surface placement. SpectoApp observes this to open/close the
    /// floating window.
    private(set) var surfaceLocation: SurfaceLocation = .none

    /// The videoId of the WatchView that currently owns the inline surface.
    var activeInlineVideoId: String?

    /// Whether the video plays in the system's Picture in Picture window,
    /// as its page reports (ADR-0085). Wherever its surface is, it stays
    /// there until the window closes: leaving its page doesn't move it.
    var isInSystemPictureInPicture = false

    /// The user's rating of the current video (optimistic; YouTube doesn't
    /// expose the initial rating cheaply, so this tracks local actions).
    private(set) var currentRating: YouTubeRating = .none

    /// Set when the floating window asks to dock back into the app.
    /// SpectoApp brings the app to the video source; YouTubeContentView
    /// opens/adopts the watch view and consumes the request.
    private(set) var popInRequest: YouTubeVideo?

    /// Up-next candidates for skip-forward (related videos from the watch page).
    private(set) var upNext: [YouTubeVideo] = []

    /// Videos the user queued, played before anything else when one ends or
    /// Next is pressed; changed through YouTubePlayerService+Queue.
    var videoQueue: [YouTubeVideo] = []
    /// How long a finished video stays before the queue's next one takes its place: time
    /// for a page that loads a new document per video to finish its own end of the old one.
    /// The iPhone app changes videos inside one page and waits for nothing.
    @ObservationIgnored var queueAdvanceDelay: Duration = .milliseconds(600)
    /// The videos a page is leaving for the current one without loading a new document (the
    /// iPhone app's web player changes videos that way; `MobilePlaybackController`). More than
    /// one when videos are chosen faster than the page changes.
    ///
    /// A new document's number tells its news from the old document's. Inside one document
    /// nothing does, so until the page reports the current video, what it still says about
    /// these is late news, and not the page moving on by itself (`followPageDriftIfNeeded`).
    @ObservationIgnored var videoIdsBeingLeftInPage: Set<String> = []
    /// Whether the queue panel shows.
    var showsQueue = false

    /// Navigation chapters for the current video, loaded from the watch page's
    /// companion `next` response.
    private(set) var chapters: [YouTubeChapter] = []

    /// "Most replayed" samples for the current video, from the same response.
    var heatmap: [YouTubeHeatmapMarker] = []

    /// The video a finished one counts down to with Autoplay on, and the
    /// whole seconds left (see YouTubePlayerService+Autoplay).
    var autoplayPendingVideo: YouTubeVideo?
    var autoplayCountdownRemaining = 0
    @ObservationIgnored var autoplayCountdownTask: Task<Void, Never>?

    /// What a watch page loaded about the video it's for: its channel and the
    /// details the player bar can show. Read through the `current…`
    /// accessors, which drop it once another video plays.
    private(set) var loadedDetails: (videoId: String, details: YouTubeWatchDetails)?

    /// Videos played earlier this session, for skip-backward.
    private var history: [YouTubeVideo] = []

    /// Set when a skip changes the video while docked inline so
    /// YouTubeContentView can open the new video's watch view.
    private(set) var skipNavigationRequest: YouTubeVideo?

    /// Whether the current video is in Watch Later: the Guest's library
    /// knows; for a Google account, a Save to Playlist list read from YouTube
    /// tells (`adoptWatchLater`), or an edit made here.
    private(set) var isInWatchLater = false

    /// Bumped as a Watch Later edit starts and as it ends, so a list read
    /// before or during one can't undo it.
    @ObservationIgnored private(set) var watchLaterEdits = 0
    /// Watch Later edits still waiting on YouTube: a list read while one is
    /// pending may predate it, whatever `watchLaterEdits` says.
    @ObservationIgnored private var watchLaterEditsInFlight = 0

    /// Fullscreen lifecycle for the regular YouTube pop-out. The controller
    /// advances this before each transition so commands and in-window controls
    /// are gated for the animations as well as the fullscreen state itself.
    var windowFullscreenPhase: YouTubeVideoWindowFullscreenPhase = .windowed

    var isWindowFullscreen: Bool {
        self.windowFullscreenPhase.blocksWindowedControls
    }

    /// Whether the pop-out window is in the Dock, out of reach with its bar,
    /// so the main window shows the bar again.
    var isFloatingWindowMiniaturized = false

    /// Caption tracks available on the current watch page.
    private(set) var captionTracks: [YouTubeCaptionTrack] = []

    /// Language code of the active caption track (nil = captions off).
    var activeCaptionLanguageCode: String?
    /// After a pick in the captions menu, the page's reports wait this long:
    /// a report sent before the player applied the pick would undo it.
    var captionSelectionHeldUntil: Date?
    static let captionSelectionHold: TimeInterval = 2

    /// Quality levels available on the current watch page.
    private(set) var qualityLevels: [String] = []

    /// The player's current quality level.
    private(set) var currentQuality: String?

    /// The level the user explicitly picked, or `nil` while quality is left on
    /// Auto. Kept apart from `currentQuality`, which the player overwrites with
    /// whatever level it actually resolved and so cannot represent "Auto".
    private(set) var userPinnedQuality: String?

    /// Audio tracks (original and dubs) the current video offers. Usually a
    /// single track; the picker only appears when there is a choice.
    private(set) var audioTracks: [YouTubeAudioTrack] = []

    /// Language-track ID of the active audio track.
    private(set) var activeAudioTrackID: String?

    /// Playback speeds the player offers for the current video.
    private(set) var playbackRates: [Double] = []

    /// The playback speed the user picked. Kept across videos for the session
    /// and re-applied when each new video starts.
    private(set) var playbackRate: Double = 1

    /// YouTube storyboard spec for the current video (drives the ambient
    /// backdrop's fine-grained live color). `nil` until fetched / unavailable.
    private(set) var storyboardSpec: String?

    /// The video id whose storyboard spec has been *resolved* — either
    /// successfully fetched, or confirmed absent after a full retry while real
    /// content (not a preroll ad) was playing. Acts as a positive+negative cache
    /// so a re-trigger for the same video is a no-op and storyboard-less videos
    /// don't re-fetch on every playback update.
    private var storyboardFetchVideoId: String?

    /// The video id whose storyboard fetch loop is currently running, to avoid
    /// spawning overlapping loops / repeated WebView evaluations for one video.
    private var storyboardFetchInFlightVideoId: String?

    /// The video whose playback options were last fetched.
    private var playbackOptionsVideoId: String?

    /// The video whose audio tracks and speeds were last fetched. Kept apart
    /// from `playbackOptionsVideoId` because they are read only once real
    /// content plays: during a preroll ad the player reports the ad's own.
    private var audioOptionsVideoId: String?

    /// Bumped by every audio track selection, so an active-track read that
    /// started earlier can't overwrite the newer choice.
    private var audioSelectionRevision = 0

    /// Bumped whenever per-video state resets, including when the same video
    /// is opened again, so an audio read from an earlier session can't land
    /// on the new one.
    private var audioReadSession = 0

    /// Each channel's saved audio and caption choices (ADR-0063). Injected so
    /// tests don't touch the shared store.
    @ObservationIgnored var channelPlaybackStore = YouTubeChannelPlaybackStore.shared

    /// Which of the channel's choices the current video already got, so a
    /// pick the user makes afterwards stands.
    @ObservationIgnored var appliedChannelPreferences: AppliedChannelPreferences = []

    /// Client used by rating actions from the playback controls.
    /// Set once by SpectoApp; optional so unit tests don't need it.
    @ObservationIgnored var youtubeClient: (any YouTubeClientProtocol)?

    // MARK: - Hooks

    /// Called right before video playback starts (PlaybackArbiter pauses music).
    var playbackWillStart: (() -> Void)?

    /// Called when the current video finishes (WatchView advances to related).
    var onVideoEnded: ((String?) -> Void)?

    // MARK: - Dependencies

    private let webKitManager: WebKitManager
    let playbackController: any YouTubeWatchPlaybackControlling
    private var usesCookieFreePlaybackDataStore = false

    /// Whether the video plays in the web player's store that keeps no cookies: the Guest's, or a
    /// signed-in viewer's short that YouTube sent to its Shorts page (ADR-0080, ADR-0084).
    var playsInCookieFreeDataStore: Bool {
        self.usesCookieFreePlaybackDataStore
    }

    private let playbackLoadingTimeout: Duration
    private let logger = DiagnosticsLogger.player

    /// What a playing video does when the inline watch view disappears
    /// (navigate-away): shrink into the player bar, pop out to the floating
    /// window, or stop. Read live so the user's setting takes effect
    /// mid-session; injected so tests stay deterministic without touching
    /// global `UserDefaults`.
    private let leaveVideoBehavior: @MainActor () -> YouTubeLeaveVideoBehavior

    init(
        webKitManager: WebKitManager = .shared,
        playbackController: (any YouTubeWatchPlaybackControlling)? = nil,
        leaveVideoBehavior: @escaping @MainActor () -> YouTubeLeaveVideoBehavior = {
            SettingsManager.shared.youtubeLeaveVideoBehavior
        },
        playbackLoadingTimeout: Duration = .seconds(15)
    ) {
        self.webKitManager = webKitManager
        self.playbackController = playbackController ?? YouTubeWatchWebView.shared
        self.leaveVideoBehavior = leaveVideoBehavior
        self.playbackLoadingTimeout = playbackLoadingTimeout
    }

    // MARK: - Commands

    /// Starts playback of a video, docked inline.
    /// - Parameter keepsSurfaceLocation: leaves a popped-out video in its
    ///   window instead of docking it inline (a reload of the same video).
    func play(
        video: YouTubeVideo,
        usesCookieFreeDataStore: Bool = false,
        startAt: Double? = nil,
        forceReload: Bool = false,
        keepsSurfaceLocation: Bool = false
    ) {
        self.clearAutoplayCountdown()
        self.beginYouTubePlaybackIntent()
        self.autoplayRecoveryRequestGeneration &+= 1
        self.shouldRecoverAutoplayTransitionOnResume = false
        // A new video the Guest left partway resumes there, as YouTube does
        // for an account. Reloads of the same video keep their own start.
        let isNewVideo = self.currentVideo?.videoId != video.videoId && !forceReload && !keepsSurfaceLocation
        let guestResume = isNewVideo && startAt == nil ? self.guestResumePosition(videoId: video.videoId) : nil
        let normalizedStartAt = Self.normalizedExplicitStartAt(startAt ?? guestResume)
        self.logger.info("YouTubePlayer: play video")
        self.usesCookieFreePlaybackDataStore = usesCookieFreeDataStore
        self.playbackWillStart?()

        if let current = self.currentVideo, current.videoId != video.videoId {
            self.rememberInHistory(current)
        }
        self.upNext = []
        self.currentVideo = video
        self.resetPlaybackOccurrenceState()
        self.desiredPlaybackIntent = .playing
        self.isExplicitPauseIntentActive = false
        self.isAwaitingResumeConfirmation = false
        self.watchActivityGeneration += 1 // a new watch began
        self.currentWatchConcluded = false
        self.isIdentityReloadInFlight = false
        self.resetPerVideoState()
        // The new page's video starts outside the system's Picture in Picture
        // window, and the old page can no longer say it left.
        self.isInSystemPictureInPicture = false
        if let normalizedStartAt {
            self.pendingExplicitStartTarget = ExplicitStartTarget(
                videoId: video.videoId,
                seconds: normalizedStartAt
            )
        }
        self.beginPlaybackLoading()
        if !keepsSurfaceLocation || self.surfaceLocation == .none {
            self.surfaceLocation = .inline
        }

        // Create the WebView on demand; containers reparent it on appear.
        self.isPageSilencedUntilResume = false
        self.restoredPageTarget = nil
        self.preparePlaybackController()
        if forceReload || normalizedStartAt != nil {
            self.playbackController.reloadVideo(videoId: video.videoId, resumeAt: normalizedStartAt)
        } else {
            self.playbackController.loadVideo(videoId: video.videoId)
        }
    }

    /// Re-points the current video under the WebView session's current
    /// (just-switched) delegated identity, preserving playback position.
    ///
    /// Watch history is recorded by the page's own stats pings, which inherit the
    /// identity of the served document. After an account switch the in-flight
    /// page is still the previous identity's document, so a full reload is needed
    /// for continued watching to record to the new account.
    func reloadCurrentVideoForAuthDataStoreChange(usesCookieFreeDataStore: Bool) {
        self.usesCookieFreePlaybackDataStore = usesCookieFreeDataStore
        guard self.currentVideo != nil else { return }
        self.reloadCurrentVideoForIdentitySwitch()
    }

    func reloadCurrentVideoForIdentitySwitch() {
        self.beginYouTubePlaybackIntent()
        guard let currentVideo = self.currentVideo else {
            self.logger.debug("Identity switch: no current video to re-point")
            return
        }
        // The like and Watch Later shown are the previous identity's.
        self.applyGuestVideoState()
        // Resume at the last real CONTENT position. During an ad, self.progress
        // tracks the ad element's time, so prefer the remembered content progress
        // to avoid resuming the content near 0 after a switch mid-ad.
        let resumeAt = self.interruptionResumeAt(for: currentVideo.videoId)
        let intendsToPlay = self.desiredPlaybackIntent == .playing
        self.logger.info("Identity switch: re-pointing current video under new session identity (resume at \(resumeAt ?? 0)s, intendsToPlay=\(intendsToPlay))")

        if !intendsToPlay {
            // Do not load an autoplaying watch page while the user is paused. The
            // current paused document is inert; reload under the new identity only
            // when the user explicitly resumes.
            self.pendingPausedIdentityReloadVideoId = currentVideo.videoId
            self.pendingPausedIdentityReloadResumeAt = resumeAt
            self.userUpdatedPendingPausedIdentityReloadSeek = false
            return
        }

        self.preparePlaybackController()
        // Defer the seek to load completion: the new <video> element does not
        // exist until the reloaded document finishes, so seeking now would be a
        // no-op against the old/torn-down page.
        self.invalidateAudioTrackRead()
        self.playbackController.reloadVideo(
            videoId: currentVideo.videoId,
            resumeAt: resumeAt
        )
        self.isIdentityReloadInFlight = true
        self.beginPlaybackLoading()
    }

    /// Returns the best native resume target for an interrupted document.
    /// Native seek intent wins until the observer proves it was applied;
    /// otherwise use the last genuine content clock. Also where the Lighter
    /// Video Player resumes an embed that fails mid-video (ADR-0075).
    func interruptionResumeAt(for videoId: String) -> Double? {
        if let pendingUserSeekTarget = self.pendingUserSeekTarget,
           pendingUserSeekTarget.videoId == videoId
        {
            return pendingUserSeekTarget.seconds
        }
        guard !self.currentWatchConcluded else { return nil }
        if let explicitStartTarget = self.explicitStartTarget(for: videoId) {
            return explicitStartTarget
        }
        guard self.lastNonAdContentVideoId == videoId,
              self.lastNonAdContentProgress > 0
        else { return nil }
        return self.lastNonAdContentProgress
    }

    private func explicitStartTarget(for videoId: String) -> Double? {
        guard self.pendingExplicitStartTarget?.videoId == videoId else { return nil }
        return self.pendingExplicitStartTarget?.seconds
    }

    func invalidateExplicitStartTargetForUserSeek() {
        self.pendingExplicitStartTarget = nil
    }

    func recordPendingUserSeek(to seconds: Double) {
        guard let videoId = self.currentVideo?.videoId else { return }
        if self.currentWatchConcluded
            || self.isAutoplayTransitionPending
            || self.shouldRecoverAutoplayTransitionOnResume
        {
            self.autoplayRecoveryRequestGeneration &+= 1
            self.isAutoplayTransitionPending = false
            self.shouldRecoverAutoplayTransitionOnResume = false
        }
        self.pendingUserSeekTarget = PendingUserSeekTarget(
            videoId: videoId,
            seconds: seconds
        )
        self.restoredPageTarget = nil
    }

    func clearPendingUserSeek() {
        self.pendingUserSeekTarget = nil
    }

    func handlePendingSeekExhausted(videoId: String, target: Double) {
        if self.restoredPageTarget?.videoId == videoId {
            self.restoredPageTarget = nil
        }
        if let explicitStartTarget = self.pendingExplicitStartTarget,
           explicitStartTarget.videoId == videoId,
           abs(explicitStartTarget.seconds - target) < 0.001
        {
            self.pendingExplicitStartTarget = nil
        }
        if let pendingUserSeekTarget = self.pendingUserSeekTarget,
           pendingUserSeekTarget.videoId == videoId,
           abs(pendingUserSeekTarget.seconds - target) < 0.001
        {
            self.pendingUserSeekTarget = nil
        }
        if self.pendingPausedIdentityReloadVideoId == videoId,
           let pendingResumeAt = self.pendingPausedIdentityReloadResumeAt,
           abs(pendingResumeAt - target) < 0.001
        {
            self.pendingPausedIdentityReloadResumeAt = self.interruptionResumeAt(for: videoId)
            self.userUpdatedPendingPausedIdentityReloadSeek = false
        }
    }

    /// Rebuilds a terminated watch-page process while preserving content
    /// position and the user's playing-versus-paused intent.
    func recoverAfterWebContentProcessTermination(resumeAtOverride: Double? = nil) {
        guard let currentVideo = self.currentVideo else { return }

        let hasPendingUserSeek = self.pendingUserSeekTarget?.videoId == currentVideo.videoId
        if self.isAutoplayTransitionPending, !hasPendingUserSeek {
            self.isAutoplayTransitionPending = false
            self.shouldRecoverAutoplayTransitionOnResume = true
            self.desiredPlaybackIntent = .paused
            self.isAwaitingResumeConfirmation = false
            self.autoplayRecoveryRequestGeneration &+= 1
            self.isPlaying = false
            self.isIdentityReloadInFlight = false
            self.finishPlaybackLoading()
            self.hasObservedPausedMedia = true
            return
        }

        let resumeAt = resumeAtOverride ?? self.interruptionResumeAt(for: currentVideo.videoId)

        if self.desiredPlaybackIntent == .paused {
            self.pendingPausedIdentityReloadVideoId = currentVideo.videoId
            self.pendingPausedIdentityReloadResumeAt = resumeAt
            self.userUpdatedPendingPausedIdentityReloadSeek = false
            self.isIdentityReloadInFlight = false
            self.isPlaying = false
            self.finishPlaybackLoading()
            return
        }

        self.invalidateAudioTrackRead()
        self.playbackController.reloadVideo(videoId: currentVideo.videoId, resumeAt: resumeAt)
        self.isPlaying = false
        self.isIdentityReloadInFlight = true
        self.beginPlaybackLoading()
    }

    /// Leaves a failed watch-page navigation in an explicitly retryable paused
    /// state instead of trusting the outgoing document as the requested video.
    func handleWebNavigationFailure(resumeAtOverride: Double? = nil) {
        self.deferCurrentVideoReload(resumeAtOverride: resumeAtOverride)
    }

    /// Toggles play/pause.
    func playPause() {
        self.beginYouTubePlaybackIntent()
        self.performPlayPause()
    }

    func performPlayPause(resumeIssuedAtMilliseconds: Double? = nil) {
        if self.isPlaying
            || self.isAwaitingResumeConfirmation
            || (self.desiredPlaybackIntent == .playing
                && !(self.hasObservedPausedMedia && !self.isPlaying))
        {
            self.performPause()
        } else {
            self.performResume(issuedAtMilliseconds: resumeIssuedAtMilliseconds)
        }
    }

    /// Resumes playback.
    func resume() {
        self.beginYouTubePlaybackIntent()
        self.performResume()
    }

    func performResume(issuedAtMilliseconds: Double? = nil) {
        self.lastResumeIssuedAtMilliseconds = issuedAtMilliseconds
            ?? Date().timeIntervalSince1970 * 1000
        self.desiredPlaybackIntent = .playing
        self.isExplicitPauseIntentActive = false
        self.isAwaitingResumeConfirmation = true
        self.hasObservedPausedMedia = false
        if self.shouldRecoverAutoplayTransitionOnResume {
            if let nextVideo = self.upNext.first {
                self.advance(to: nextVideo)
            } else {
                // Keep the deferred marker armed while lookup is in flight. A
                // pause may cancel this request generation, but the next resume
                // must retry rather than play the invalidated concluded page.
                self.autoplayRecoveryRequestGeneration &+= 1
                let recoveryGeneration = self.autoplayRecoveryRequestGeneration
                let expectedVideoId = self.currentVideo?.videoId
                Task { @MainActor in
                    await self.recoverAutoplayTransition(
                        expectedVideoId: expectedVideoId,
                        generation: recoveryGeneration
                    )
                }
            }
            return
        }
        self.autoplayRecoveryRequestGeneration &+= 1
        self.restoredPageTarget = nil
        if self.reloadPendingPausedIdentitySwitchForUserResume() {
            return
        }
        self.playbackWillStart?()
        self.unsilencePageIfNeeded()
        self.playbackController.play()
    }

    /// Loads the paused video's page again for a resume, at its saved
    /// position: after a deferred reload (an account switch, a failed load)
    /// or after its page was freed (ADR-0074).
    @discardableResult
    private func reloadPendingPausedIdentitySwitchForUserResume() -> Bool {
        guard let currentVideo = self.currentVideo else { return false }
        let hasDeferredReload = self.pendingPausedIdentityReloadVideoId == currentVideo.videoId
        guard hasDeferredReload || self.isPageUnloaded else {
            return false
        }

        let resumeAt = hasDeferredReload ? self.pendingPausedIdentityReloadResumeAt : nil
        self.pendingPausedIdentityReloadVideoId = nil
        self.pendingPausedIdentityReloadResumeAt = nil
        self.userUpdatedPendingPausedIdentityReloadSeek = false
        self.pausedIdentityReloadAwaitingFirstUpdate = false
        self.restoredPageTarget = nil
        self.playbackWillStart?()
        self.unsilencePageIfNeeded()
        self.preparePlaybackController()
        self.invalidateAudioTrackRead()
        self.playbackController.reloadVideo(videoId: currentVideo.videoId, resumeAt: resumeAt)
        self.desiredPlaybackIntent = .playing
        self.isExplicitPauseIntentActive = false
        self.isIdentityReloadInFlight = true
        self.beginPlaybackLoading()
        return true
    }

    /// Pauses playback.
    func pause() {
        self.beginYouTubePlaybackIntent()
        self.performPause()
    }

    func performPause() {
        self.autoplayRecoveryRequestGeneration &+= 1
        self.activateExplicitPauseIntent()
        let didCancelPendingLoad = self.playbackController.cancelPendingLoad()
        if didCancelPendingLoad {
            // Cancellation synchronously re-enters the service's retry path.
            // Reassert the terminal user intent before issuing the raw pause.
            self.activateExplicitPauseIntent()
        }
        self.playbackController.pause()
    }

    func activateExplicitPauseIntent() {
        self.desiredPlaybackIntent = .paused
        self.isExplicitPauseIntentActive = true
        self.isAwaitingResumeConfirmation = false
        self.hasObservedPausedMedia = true
        self.deferInFlightIdentityReloadIfNeeded()
    }

    private func deferInFlightIdentityReloadIfNeeded() {
        if self.isIdentityReloadInFlight, let currentVideo = self.currentVideo {
            self.pendingPausedIdentityReloadVideoId = currentVideo.videoId
            self.pendingPausedIdentityReloadResumeAt = self.interruptionResumeAt(for: currentVideo.videoId)
            self.userUpdatedPendingPausedIdentityReloadSeek = false
            self.pausedIdentityReloadAwaitingFirstUpdate = true
            self.isIdentityReloadInFlight = false
        }
        self.isPlaying = false
        self.finishPlaybackLoading()
    }

    /// Stops playback entirely and releases the surface.
    func stop() {
        self.clearAutoplayCountdown()
        self.beginYouTubePlaybackIntent()
        self.autoplayRecoveryRequestGeneration &+= 1
        self.shouldRecoverAutoplayTransitionOnResume = false
        self.logger.info("YouTubePlayer: stop")
        // Closing/stopping a video that accrued progress changes its resume
        // state in history, so signal the conclusion before clearing — this
        // covers closing the floating window (windowWillClose -> stop), closing
        // the video in the player bar, and navigating away with Stop chosen
        // (inlineSurfaceWillDisappear -> stop) after a partial watch, none of
        // which emits a skip or finish event. `signalWatchConclusion`
        // de-dupes, so a close right after a natural end (already signalled)
        // does not re-signal the finished video.
        if self.currentVideo != nil, self.progress > 0 {
            if self.signalWatchConclusion() {
                self.watchActivityGeneration += 1
            }
        }
        self.currentVideo = nil
        self.isInSystemPictureInPicture = false
        self.resetPlaybackOccurrenceState()
        self.desiredPlaybackIntent = .paused
        // Teardown invalidates the document generation, but retain the native
        // pause fence until the next play/resume in case a callback was already
        // admitted to main-actor work before teardown began.
        self.isExplicitPauseIntentActive = true
        self.isAwaitingResumeConfirmation = false
        self.isPlaying = false
        self.finishPlaybackLoading()
        self.isIdentityReloadInFlight = false
        self.progress = 0
        self.duration = 0
        self.isShowingAd = false
        self.resetPerVideoState()
        self.surfaceLocation = .none
        self.activeInlineVideoId = nil
        self.popInRequest = nil
        self.upNext = []
        self.history = []
        self.skipNavigationRequest = nil
        self.pauseInPlaceOnDisappear = false
        self.isPageUnloaded = false
        self.isPageSilencedUntilResume = false
        self.restoredPageTarget = nil
        self.playbackController.tearDown()
    }

    // MARK: - Skipping

    /// Supplies up-next candidates (the watch page's related list).
    func setUpNext(_ videos: [YouTubeVideo]) {
        let currentId = self.currentVideo?.videoId
        self.upNext = videos.filter { $0.videoId != currentId && !$0.isShort }
    }

    /// Skips to the next video (first up-next candidate; fetched lazily
    /// when none are known, e.g. when playing in the floating window).
    func skipForward() async {
        let playbackIntentGeneration = self.beginYouTubePlaybackIntent()
        await self.skipForward(ownedBy: playbackIntentGeneration)
    }

    func skipForward(ownedBy playbackIntentGeneration: UInt64) async {
        guard let current = self.currentVideo, !self.advanceToQueuedVideo() else { return }

        var target = self.upNext.first
        if target == nil, let client = self.youtubeClient {
            target = await (try? client.getWatchNext(videoId: current.videoId))?
                .related.first { !$0.isShort }
            guard self.youtubePlaybackIntentGeneration == playbackIntentGeneration,
                  self.currentVideo?.videoId == current.videoId
            else { return }
        }
        guard let next = target else { return }
        // `advance` deliberately preserves the already-admitted intent generation and
        // timestamp; it must not restamp an async remote-next completion.
        self.advance(to: next)
    }

    /// Skips back to the previously played video, or restarts the current
    /// one when there is no history.
    func skipBackward() {
        self.beginYouTubePlaybackIntent()
        self.skipBackwardWithoutBeginningIntent()
    }

    func skipBackwardWithoutBeginningIntent() {
        if let previous = self.history.popLast() {
            self.advance(to: previous, recordingHistory: false)
        } else {
            self.seek(to: 0)
        }
    }

    func advance(to video: YouTubeVideo, recordingHistory: Bool = true) {
        self.clearAutoplayCountdown()
        self.autoplayRecoveryRequestGeneration &+= 1
        self.shouldRecoverAutoplayTransitionOnResume = false
        self.logger.info("YouTubePlayer: advancing to another video")
        if recordingHistory, let current = self.currentVideo {
            self.rememberInHistory(current)
        }
        self.upNext.removeAll { $0.videoId == video.videoId }
        self.videoQueue.removeAll { $0.videoId == video.videoId }

        self.playbackWillStart?()
        self.currentVideo = video
        self.resetPlaybackOccurrenceState()
        self.desiredPlaybackIntent = .playing
        self.isExplicitPauseIntentActive = false
        // A skip concludes the prior watch (deduped) and begins a new one.
        self.signalWatchConclusion()
        self.watchActivityGeneration += 1
        self.currentWatchConcluded = false
        self.isIdentityReloadInFlight = false
        self.resetPerVideoState()
        self.beginPlaybackLoading()
        self.isPageSilencedUntilResume = false
        self.restoredPageTarget = nil
        self.preparePlaybackController()
        // A video the Guest left partway resumes there, as in `play`.
        self.loadVideo(videoId: video.videoId, resumeAt: self.guestResumePosition(videoId: video.videoId))

        // Keep the surface where it is; when docked inline the content view
        // opens the new video's watch view.
        if self.surfaceLocation == .inline {
            self.skipNavigationRequest = video
        }
    }

    private func recoverAutoplayTransition(
        expectedVideoId: String?,
        generation: UInt64
    ) async {
        guard let expectedVideoId,
              let client = self.youtubeClient
        else {
            self.finishFailedAutoplayRecovery(generation: generation)
            return
        }
        let nextVideo = await (try? client.getWatchNext(videoId: expectedVideoId))?
            .related.first { !$0.isShort }
        guard generation == self.autoplayRecoveryRequestGeneration,
              self.currentVideo?.videoId == expectedVideoId,
              self.desiredPlaybackIntent == .playing
        else { return }
        guard let nextVideo else {
            self.finishFailedAutoplayRecovery(generation: generation)
            return
        }
        self.advance(to: nextVideo)
    }

    private func finishFailedAutoplayRecovery(generation: UInt64) {
        guard generation == self.autoplayRecoveryRequestGeneration else { return }
        self.shouldRecoverAutoplayTransitionOnResume = true
        self.desiredPlaybackIntent = .paused
        self.isAwaitingResumeConfirmation = false
        self.hasObservedPausedMedia = true
    }

    private func rememberInHistory(_ video: YouTubeVideo) {
        self.history.append(video)
        if self.history.count > 50 {
            self.history.removeFirst()
        }
    }

    /// The like and Watch Later of the current video: the Guest's library
    /// knows them; a Google account starts from none, as before.
    private func applyGuestVideoState() {
        let guestState = self.currentVideo.flatMap { self.youtubeClient?.guestVideoState(videoId: $0.videoId) }
        self.currentRating = guestState?.rating ?? .none
        self.isInWatchLater = guestState?.isInWatchLater ?? false
    }

    /// Clears state that is scoped to a single video.
    private func resetPerVideoState() {
        self.progress = 0
        self.duration = 0
        self.applyGuestVideoState()
        self.chapters = []
        self.heatmap = []
        self.captionTracks = []
        self.activeCaptionLanguageCode = nil
        self.captionSelectionHeldUntil = nil
        self.qualityLevels = []
        self.currentQuality = nil
        self.userPinnedQuality = nil
        self.audioTracks = []
        self.activeAudioTrackID = nil
        self.playbackRates = []
        self.currentMediaIsLive = false
        self.isLiveSeekable = false
        self.storyboardSpec = nil
        self.storyboardFetchVideoId = nil
        self.storyboardFetchInFlightVideoId = nil
        self.playbackOptionsVideoId = nil
        self.audioOptionsVideoId = nil
        self.audioReadSession &+= 1
        self.appliedChannelPreferences = []
        // A genuinely new video starts under the user's own intent; never inherit
        // a deferred identity-reload latch from a prior video.
        self.pendingPausedIdentityReloadVideoId = nil
        self.pendingPausedIdentityReloadResumeAt = nil
        self.userUpdatedPendingPausedIdentityReloadSeek = false
        self.pausedIdentityReloadAwaitingFirstUpdate = false
        self.pendingExplicitStartTarget = nil
        self.pendingUserSeekTarget = nil
        self.isAutoplayTransitionPending = false
        self.shouldRecoverAutoplayTransitionOnResume = false
        self.lastNonAdContentProgress = 0
        self.lastNonAdContentVideoId = nil
        self.hasObservedPausedMedia = false
        self.isAwaitingResumeConfirmation = false
        self.clearRelativeSeekCoalescingTarget()
    }

    // MARK: - Captions & Quality

    /// Loads the caption tracks and quality levels the watch page offers.
    /// Retries briefly — the captions module often isn't ready the moment
    /// playback starts — and reads the player's actual caption state
    /// (YouTube persists captions-on across sessions).
    func refreshPlaybackOptions() async {
        let videoId = self.currentVideo?.videoId
        for attempt in 0 ..< 3 {
            let tracks = await self.playbackController.availableCaptionTracks()
            guard self.currentVideo?.videoId == videoId else { return }

            self.captionTracks = tracks
            let levels = await self.playbackController.availableQualityLevels()
            // The player accepts "auto" even when it does not advertise it, and
            // the menu needs that row to represent an unpinned quality.
            self.qualityLevels = levels.isEmpty || levels.contains("auto")
                ? levels
                : levels + ["auto"]
            self.currentQuality = await self.playbackController.currentQualityLevel()
            self.activeCaptionLanguageCode = await self.playbackController.currentCaptionLanguageCode()

            if !tracks.isEmpty {
                self.applyChannelCaptionPreferenceIfNeeded()
                return
            }
            if attempt == 2 {
                return
            }
            try? await Task.sleep(for: .milliseconds(1500))
        }
    }

    /// Starts the cosmetic storyboard refresh from a synchronous playback-state
    /// update only when a task is actually needed. This avoids allocating a new
    /// `Task` every 1 Hz progress tick once a fetch is in-flight or already
    /// resolved for the current video.
    @discardableResult
    func startStoryboardSpecRefreshIfNeeded() -> Bool {
        guard let videoId = self.currentVideo?.videoId,
              self.beginStoryboardSpecRefreshIfNeeded(videoId: videoId)
        else { return false }

        Task {
            await self.fetchStoryboardSpec(for: videoId)
        }
        return true
    }

    private func beginStoryboardSpecRefreshIfNeeded(videoId: String) -> Bool {
        // Already resolved this exact video (got a spec, or confirmed it has
        // none after a full retry) — nothing to do. The trigger only calls this
        // for real content, never during a preroll ad, so a resolved `nil` here
        // is a genuine "no storyboard" and is safe to cache as a negative result
        // instead of re-fetching on every 1 Hz playback update.
        if self.storyboardFetchVideoId == videoId {
            return false
        }
        if self.storyboardFetchInFlightVideoId == videoId {
            return false
        }
        self.storyboardFetchInFlightVideoId = videoId
        // Drop any spec from a previous video before awaiting the refetch.
        self.storyboardSpec = nil
        self.storyboardFetchVideoId = nil
        return true
    }

    private func fetchStoryboardSpec(for videoId: String) async {
        defer {
            if self.storyboardFetchInFlightVideoId == videoId {
                self.storyboardFetchInFlightVideoId = nil
            }
        }

        for attempt in 0 ..< 3 {
            let spec = await self.playbackController.storyboardSpec(expectedVideoId: videoId)
            guard self.currentVideo?.videoId == videoId else { return }
            if let spec {
                self.storyboardSpec = spec
                self.storyboardFetchVideoId = videoId
                return
            }
            if attempt == 2 {
                // Retries exhausted on real content: cache the negative result
                // so we don't loop forever on a storyboard-less video.
                self.storyboardFetchVideoId = videoId
                return
            }
            try? await Task.sleep(for: .milliseconds(1500))
        }
    }

    // MARK: - AirPlay

    /// Shows the system AirPlay picker for the video element.
    func showAirPlayPicker(at screenPoint: CGPoint? = nil) {
        self.playbackController.showAirPlayPicker(at: screenPoint)
    }

    // MARK: - Rating

    /// Toggles a like on the current video (optimistic with rollback).
    func toggleLike() async {
        await self.setRating(self.currentRating == .like ? .none : .like)
    }

    /// Toggles a dislike on the current video (optimistic with rollback).
    func toggleDislike() async {
        await self.setRating(self.currentRating == .dislike ? .none : .dislike)
    }

    private func setRating(_ newRating: YouTubeRating) async {
        guard let video = self.currentVideo, let client = self.youtubeClient else { return }
        let previous = self.currentRating
        self.currentRating = newRating
        do {
            try await client.rateVideo(videoId: video.videoId, rating: newRating)
        } catch {
            self.logger.error("Failed to rate video: \(error.localizedDescription)")
            self.currentRating = previous
        }
    }

    /// Set by the source toggle right before switching away from the video
    /// source: the inline surface pauses in place (no pop-out window) and
    /// the restored watch view re-adopts it when the user comes back.
    private var pauseInPlaceOnDisappear = false
}

// MARK: - Watch Later

extension YouTubePlayerService {
    /// Adds/removes the current video from Watch Later (optimistic with
    /// rollback); true once the edit went through.
    @discardableResult
    func toggleWatchLater() async -> Bool {
        guard let video = self.currentVideo, let client = self.youtubeClient else { return false }
        self.watchLaterEdits += 1
        self.watchLaterEditsInFlight += 1
        defer {
            self.watchLaterEdits += 1
            self.watchLaterEditsInFlight -= 1
        }
        let wasInWatchLater = self.isInWatchLater
        self.isInWatchLater = !wasInWatchLater
        do {
            if wasInWatchLater {
                try await client.removeFromWatchLater(videoId: video.videoId)
            } else {
                try await client.addToWatchLater(videoId: video.videoId)
            }
            return true
        } catch {
            self.logger.error("Failed to edit Watch Later: \(error.localizedDescription)")
            self.isInWatchLater = wasInWatchLater
            return false
        }
    }

    /// Takes Watch Later's checkmark from a Save to Playlist list read for
    /// `videoId`, which is how a Google account's player learns a video was
    /// already there. Ignored once another video plays, while a Watch Later
    /// edit is pending, or when one started or ended since `editsAtRead`
    /// (`watchLaterEdits` as the read began).
    func adoptWatchLater(_ isInWatchLater: Bool, videoId: String, editsAtRead: Int) {
        guard self.currentVideo?.videoId == videoId,
              self.watchLaterEditsInFlight == 0,
              editsAtRead == self.watchLaterEdits
        else { return }
        self.isInWatchLater = isInWatchLater
    }
}

// MARK: - Deferred Reloads

extension YouTubePlayerService {
    /// Preserves the newly selected native video when its provisional WebView
    /// load is intentionally cancelled (for example, switching sources mid-load).
    /// The outgoing page belongs to the previous video and must not be restored
    /// as authoritative; resume reloads the selected video instead.
    func handleWebNavigationCancellation(resumeAtOverride: Double? = nil) {
        self.deferCurrentVideoReload(resumeAtOverride: resumeAtOverride)
    }

    private func deferCurrentVideoReload(resumeAtOverride: Double? = nil) {
        guard let currentVideo = self.currentVideo else { return }
        self.pendingPausedIdentityReloadVideoId = currentVideo.videoId
        self.pendingPausedIdentityReloadResumeAt = resumeAtOverride
            ?? self.interruptionResumeAt(for: currentVideo.videoId)
        self.userUpdatedPendingPausedIdentityReloadSeek = false
        self.isIdentityReloadInFlight = false
        self.desiredPlaybackIntent = .paused
        // A navigation may have finished before its media became ready, leaving
        // no tracked load for the controller to cancel. Keep late playing
        // samples from re-authorizing that document or consuming the deferred
        // reload before an explicit user resume.
        self.isExplicitPauseIntentActive = true
        self.isAwaitingResumeConfirmation = false
        self.hasObservedPausedMedia = true
        self.isPlaying = false
        self.finishPlaybackLoading()
    }
}

// MARK: - PlaybackLoadingWait

/// The wait for a video to start.
private struct PlaybackLoadingWait {
    /// When the load is given up, unless this is moved on first.
    var deadline: ContinuousClock.Instant?
    /// Where the advertisement was when it last moved the wait on: one that stands still
    /// doesn't move it again.
    var advertisementProgress: Double?
}

extension YouTubePlayerService {
    private func beginPlaybackLoading() {
        self.playbackLoadingTimeoutTask?.cancel()
        self.playbackLoadingGeneration &+= 1
        let loadingGeneration = self.playbackLoadingGeneration
        self.isPlaybackLoading = true

        let clock = ContinuousClock()
        self.playbackLoadingWait = PlaybackLoadingWait(
            deadline: clock.now.advanced(by: self.playbackLoadingTimeout)
        )
        let videoId = self.currentVideo?.videoId
        self.playbackLoadingTimeoutTask = Task { [weak self] in
            while true {
                guard let deadline = self?.playbackLoadingWait.deadline else { return }
                do {
                    try await Task.sleep(until: deadline, clock: clock)
                } catch {
                    return
                }
                guard !Task.isCancelled,
                      let self,
                      self.playbackLoadingGeneration == loadingGeneration,
                      self.isPlaybackLoading,
                      self.currentVideo?.videoId == videoId
                else { return }
                // Moved on while this slept (`extendPlaybackLoading`): wait out the rest.
                if let moved = self.playbackLoadingWait.deadline, clock.now < moved {
                    continue
                }
                if !self.playbackController.cancelPendingLoad() {
                    self.deferCurrentVideoReload()
                }
                return
            }
        }
    }

    private func finishPlaybackLoading() {
        self.playbackLoadingGeneration &+= 1
        self.isPlaybackLoading = false
        self.playbackLoadingWait = PlaybackLoadingWait()
        self.playbackLoadingTimeoutTask?.cancel()
        self.playbackLoadingTimeoutTask = nil
    }

    /// Gives a load that is still waited for its whole time again.
    ///
    /// The wait is for a player that has the video and doesn't start it. A player that only now
    /// got the video (the iPhone looks for a stream of its own first), or one that is playing an
    /// advertisement before it, is not that, and giving the load up there leaves the viewer with
    /// a video that never starts, however often they press Play.
    func extendPlaybackLoading() {
        guard self.isPlaybackLoading else { return }
        self.playbackLoadingWait.deadline = ContinuousClock.now.advanced(by: self.playbackLoadingTimeout)
    }

    /// Prepares the surface for a switch to the music source: pause in place,
    /// keep everything loaded for restore. A video in the YouTube player bar
    /// pauses there too, since that bar leaves the screen with YouTube.
    func prepareForSourceSwitch() {
        guard self.currentVideo != nil else { return }
        // In the system's Picture in Picture window the video is on screen
        // whatever the app shows; music starting pauses it as usual.
        guard !self.isInSystemPictureInPicture else { return }
        switch self.surfaceLocation {
        case .inline:
            if self.desiredPlaybackIntent == .playing {
                self.pause()
            }
            self.pauseInPlaceOnDisappear = true
        case .playerBar:
            if self.desiredPlaybackIntent == .playing {
                self.pause()
            }
        case .none, .floating:
            break
        }
    }

    /// A WatchView for `videoId` is disappearing. If it owns the inline
    /// surface, hand off as Settings says: a playing video shrinks into the
    /// player bar, pops out to the floating window, or stops; a paused one
    /// stops — or, during a source switch, stays paused in place.
    func inlineSurfaceWillDisappear(videoId: String) {
        guard self.activeInlineVideoId == videoId else { return }
        self.activeInlineVideoId = nil

        guard self.currentVideo?.videoId == videoId, self.surfaceLocation == .inline else {
            self.pauseInPlaceOnDisappear = false
            return
        }

        // In the system's Picture in Picture window the video goes on as it
        // is, playing or paused, whatever leaving a video does: its web view
        // waits in the player bar's slot, under the slot's Picture in Picture
        // mark, so the page stays in a window and can say when the window
        // closes. Closing it shows the video there (ADR-0085).
        if self.isInSystemPictureInPicture {
            self.pauseInPlaceOnDisappear = false
            self.dockInPlayerBar()
            return
        }

        if self.pauseInPlaceOnDisappear {
            self.pauseInPlaceOnDisappear = false
            // Surface stays .inline and paused; returning to the video
            // source re-adopts it on the same watch view.
            return
        }

        guard self.isPlaying else {
            // Paused: stop instead of leaving a detached surface.
            self.stop()
            return
        }
        switch self.leaveVideoBehavior() {
        case .shrinkIntoPlayerBar:
            self.dockInPlayerBar()
        case .popOutToWindow:
            self.popOutToWindow()
        case .stop:
            self.stop()
        }
    }

    // MARK: - Bridge Callbacks

    /// A `STATE_UPDATE` payload from the watch page observer script.
    struct PlaybackUpdate {
        let isPlaying: Bool
        let progress: Double
        let duration: Double
        var hasReadyMedia = false
        var hasMediaError = false
        var videoId: String?
        var boundVideoId: String?
        var title: String?
        var isAd = false
        var isLive = false
        /// A live stream the viewer can rewind: progress and duration count
        /// within its seekable window.
        var isLiveDvr = false
        var didApplyPendingSeek = false
        var didFailPendingSeek = false
        var pendingSeekTarget: Double?
        var pendingSeekVideoId: String?
        var pendingSeekAttempt: UInt64?
        var nativePausePending = false
        /// The caption track the page shows: its code, empty while captions
        /// are off, or nil when the player can't say yet.
        var captionTrack: String?
        /// When the user input that started this playback in the page
        /// happened (a click on the video, a key the player handles), while
        /// it plays; nil for a play the page started on its own.
        var userPlayInputAtMilliseconds: Double?
        var eventIssuedAtMilliseconds: Double?
        var playbackOccurrence: YouTubePlaybackOccurrence?
    }

    /// Applies a `STATE_UPDATE` from the watch page observer script.
    func updatePlaybackState(_ update: PlaybackUpdate) {
        if !self.videoIdsBeingLeftInPage.isEmpty {
            if update.videoId == self.currentVideo?.videoId {
                self.videoIdsBeingLeftInPage = []
            } else if [update.videoId, update.boundVideoId].contains(where: { $0.map(self.videoIdsBeingLeftInPage.contains) == true }) {
                return
            }
        }
        self.recordPostConclusionAutoplayTransitionIfNeeded(update)
        guard self.acceptsPlaybackOccurrence(update.playbackOccurrence) else { return }
        self.resumeForUserStartedPagePlayback(update)
        let reconciledPlayingState = self.reconciledPlayingState(for: update)
        guard self.currentVideo != nil else {
            if reconciledPlayingState.wasSuppressed {
                self.playbackController.pause()
            }
            return
        }
        self.bindPlaybackOccurrence(update.playbackOccurrence)
        self.syncCaptionState(reportedTrack: update.captionTrack)
        let effectiveIsPlaying = reconciledPlayingState.isPlaying
        let shouldPreserveTerminalIntent = self.currentWatchConcluded
            && self.desiredPlaybackIntent == .paused
            && !update.hasReadyMedia
        self.reconcileObservedPauseIntent(update)
        self.reconcileDesiredPlaybackIntent(
            for: update,
            effectiveIsPlaying: effectiveIsPlaying,
            shouldPreserveTerminalIntent: shouldPreserveTerminalIntent
        )

        let completedIdentityReload = self.isIdentityReloadInFlight
            || self.pausedIdentityReloadAwaitingFirstUpdate
        guard !self.reconcilePendingPausedIdentityReload(
            for: update,
            effectiveIsPlaying: effectiveIsPlaying,
            completedIdentityReload: completedIdentityReload
        ) else { return }
        self.completeIdentityReloadIfNeeded(completedIdentityReload)

        // A bridge update from the newly accepted document proves a successful
        // reload. Later pause/resume must control that document directly rather
        // than scheduling another identity reload.
        self.isIdentityReloadInFlight = false
        self.acknowledgeExplicitStartTarget(with: update)
        self.acknowledgePendingUserSeek(with: update)
        self.applyPlaybackSnapshot(update, effectiveIsPlaying: effectiveIsPlaying)
        self.reopenConcludedWatchIfNeeded(update, effectiveIsPlaying: effectiveIsPlaying)
        self.refreshPlaybackMetadataIfNeeded(update, effectiveIsPlaying: effectiveIsPlaying)
        self.followPageDriftIfNeeded(update)
        self.finishPlaybackLoadingIfReady(update)
        self.deferMediaErrorIfNeeded(update)
        self.completeAutoplayTransitionIfNeeded(update)
        self.recordReadyContentProgressIfPossible(update)

        if reconciledPlayingState.wasSuppressed {
            self.playbackController.pause()
        }
    }

    /// A concluded media occurrence can keep emitting loading/ad snapshots while
    /// YouTube prepares autoplay. Record only the recovery marker before stale
    /// occurrence filtering; the rejected snapshot must not mutate normal state.
    func recordPostConclusionAutoplayTransitionIfNeeded(_ update: PlaybackUpdate) {
        guard self.currentVideo != nil,
              self.currentWatchConcluded,
              self.desiredPlaybackIntent == .paused,
              self.pendingUserSeekTarget == nil,
              update.isAd || !update.hasReadyMedia
        else { return }
        self.isAutoplayTransitionPending = true
    }

    private func reconcileDesiredPlaybackIntent(
        for update: PlaybackUpdate,
        effectiveIsPlaying: Bool,
        shouldPreserveTerminalIntent: Bool
    ) {
        if effectiveIsPlaying {
            // Accepted playback (including YouTube autoplay/SPA drift) becomes
            // the authoritative requested-play intent for future recovery.
            let isCurrentResumeSample = if self.isAwaitingResumeConfirmation,
                                           let lastResumeIssuedAtMilliseconds,
                                           let eventIssuedAtMilliseconds = update.eventIssuedAtMilliseconds
            {
                eventIssuedAtMilliseconds >= lastResumeIssuedAtMilliseconds
            } else {
                true
            }
            if !shouldPreserveTerminalIntent,
               !update.nativePausePending,
               isCurrentResumeSample
            {
                self.desiredPlaybackIntent = .playing
                self.isAwaitingResumeConfirmation = false
            }
            self.hasObservedPausedMedia = false
        } else if update.hasReadyMedia {
            self.hasObservedPausedMedia = true
        }
    }

    @discardableResult
    private func reconcilePendingPausedIdentityReload(
        for update: PlaybackUpdate,
        effectiveIsPlaying: Bool,
        completedIdentityReload: Bool
    ) -> Bool {
        guard let pendingId = self.pendingPausedIdentityReloadVideoId,
              pendingId == (update.videoId ?? self.currentVideo?.videoId)
        else { return false }

        if effectiveIsPlaying, !completedIdentityReload {
            if self.pendingPausedIdentityReloadResumeAt == nil {
                self.pendingPausedIdentityReloadResumeAt =
                    self.explicitStartTarget(for: pendingId)
                        ?? self.deferredIdentityReloadResumeProgress(for: update)
            }
            _ = self.reloadPendingPausedIdentitySwitchForUserResume()
            return true
        }
        if !effectiveIsPlaying, !self.userUpdatedPendingPausedIdentityReloadSeek {
            self.pendingPausedIdentityReloadResumeAt =
                self.explicitStartTarget(for: pendingId)
                    ?? self.deferredIdentityReloadResumeProgress(for: update)
        }
        return false
    }

    private func completeIdentityReloadIfNeeded(_ completedIdentityReload: Bool) {
        guard completedIdentityReload else { return }
        self.pendingPausedIdentityReloadVideoId = nil
        self.pendingPausedIdentityReloadResumeAt = nil
        self.userUpdatedPendingPausedIdentityReloadSeek = false
        self.pausedIdentityReloadAwaitingFirstUpdate = false
    }

    private func applyPlaybackSnapshot(
        _ update: PlaybackUpdate,
        effectiveIsPlaying: Bool
    ) {
        // YouTube can start the next video on its own (SPA navigation);
        // make sure music yields whenever video audio actually starts.
        if effectiveIsPlaying, !self.isPlaying {
            self.playbackWillStart?()
        }

        self.isPlaying = effectiveIsPlaying
        if self.holdsRestoredPagePosition(for: update, effectiveIsPlaying: effectiveIsPlaying) {
            // A freed video shown again stays where it was on the seek bar
            // until its new page gets there (ADR-0074).
            if update.duration > 0 {
                self.duration = update.duration
            }
        } else {
            self.progress = update.progress
            self.duration = update.duration
        }
        self.isShowingAd = update.isAd
        if !update.isAd,
           update.hasReadyMedia,
           let metadataVideoId = update.videoId,
           update.boundVideoId == metadataVideoId
        {
            let resolvedIsLive = update.isLive || self.currentVideo?.isLive == true
            self.currentMediaIsLive = resolvedIsLive
            self.isLiveSeekable = resolvedIsLive && update.isLiveDvr
            if resolvedIsLive {
                self.updateCurrentVideoLiveness(true, videoId: metadataVideoId)
            }
        }
    }

    private func finishPlaybackLoadingIfReady(_ update: PlaybackUpdate) {
        guard self.readyMediaBelongsToCurrentPlayback(update) else {
            self.extendPlaybackLoadingForAdvertisement(update)
            return
        }
        self.finishPlaybackLoading()
    }

    /// YouTube's player can report an advertisement under the advertisement's own ID, and one
    /// before the video then never counts as the video's media. It is the page at work all the
    /// same: while the player says it plays something else, that this is an advertisement, and
    /// the advertisement moves, the wait goes on.
    ///
    /// Everything else gets no more time, because giving the load up is what lets Play load the
    /// video afresh: an advertisement that is paused or has stopped moving, and media reported
    /// under the video's ID that isn't bound to it.
    private func extendPlaybackLoadingForAdvertisement(_ update: PlaybackUpdate) {
        guard self.isPlaybackLoading,
              update.isAd, update.isPlaying, update.hasReadyMedia, !update.hasMediaError,
              let reportedVideoId = update.videoId,
              reportedVideoId != self.currentVideo?.videoId,
              update.progress != self.playbackLoadingWait.advertisementProgress
        else { return }
        self.playbackLoadingWait.advertisementProgress = update.progress
        self.extendPlaybackLoading()
    }

    private func readyMediaBelongsToCurrentPlayback(_ update: PlaybackUpdate) -> Bool {
        guard update.hasReadyMedia, !update.hasMediaError else { return false }
        // Preroll and midroll ads use the selected video's media element and are
        // sufficient to replace the initial black loading surface, but a queued
        // ad snapshot from outgoing media must not finish a newer video's load.
        if update.isAd {
            return update.boundVideoId == self.currentVideo?.videoId
        }
        guard let currentVideoId = self.currentVideo?.videoId else { return false }
        return update.videoId == currentVideoId && update.boundVideoId == currentVideoId
    }

    private func deferMediaErrorIfNeeded(_ update: PlaybackUpdate) {
        guard self.mediaErrorBelongsToCurrentContent(update) else { return }
        self.deferCurrentVideoReload()
    }

    private func mediaErrorBelongsToCurrentContent(_ update: PlaybackUpdate) -> Bool {
        guard update.hasMediaError,
              !update.isAd,
              let currentVideoId = self.currentVideo?.videoId
        else { return false }

        if let boundVideoId = update.boundVideoId,
           boundVideoId != currentVideoId
        {
            return false
        }
        return update.videoId == nil || update.videoId == currentVideoId
    }

    private func reopenConcludedWatchIfNeeded(
        _ update: PlaybackUpdate,
        effectiveIsPlaying: Bool
    ) {
        // A concluded video that is playing again (replayed via the player bar or
        // a seek back after it finished) begins a fresh watch — clear the
        // conclusion flag so its later stop/finish signals the new partial
        // rewatch instead of being deduped. Only when it's the same current video
        // still playing real content (drift to a different id is handled below
        // and starts its own unconcluded watch).
        if self.currentWatchConcluded,
           effectiveIsPlaying,
           !update.isAd,
           let videoId = update.videoId,
           videoId == self.currentVideo?.videoId
        {
            self.currentWatchConcluded = false
        }
    }

    private func completeAutoplayTransitionIfNeeded(_ update: PlaybackUpdate) {
        guard self.isAutoplayTransitionPending,
              !self.currentWatchConcluded,
              !update.isAd,
              update.hasReadyMedia,
              let boundVideoId = update.boundVideoId,
              boundVideoId == self.currentVideo?.videoId
        else { return }
        self.isAutoplayTransitionPending = false
    }

    private func refreshPlaybackMetadataIfNeeded(
        _ update: PlaybackUpdate,
        effectiveIsPlaying: Bool
    ) {
        // Fetch captions/quality options once per video, after playback starts
        // (the player APIs aren't ready before that).
        if effectiveIsPlaying,
           let videoId = self.currentVideo?.videoId,
           self.playbackOptionsVideoId != videoId
        {
            self.playbackOptionsVideoId = videoId
            Task {
                await self.refreshPlaybackOptions()
            }
        }

        // Audio tracks and speed belong to the content, so wait out a preroll
        // ad before reading them. They retry on their own schedule,
        // independent of whether captions are ready.
        if effectiveIsPlaying,
           !update.isAd,
           let videoId = self.currentVideo?.videoId,
           self.audioOptionsVideoId != videoId
        {
            self.audioOptionsVideoId = videoId
            Task {
                await self.refreshAudioAndSpeedOptions()
            }
        }

        // A channel's captions choice waits out a preroll ad as well: captions
        // set during one may not carry over to the video.
        if !update.isAd {
            self.applyChannelCaptionPreferenceIfNeeded()
        }

        // The storyboard spec drives the progress bar's frame preview and the
        // `.live` ambient backdrop, so fetch it once real content (not a
        // preroll ad) plays: one page script per video. Not gated on the
        // one-shot playback-options branch above, so it also fires when content
        // starts after an ad. `startStoryboardSpecRefreshIfNeeded` is
        // synchronously guarded, so repeated playback updates do not allocate a
        // new Task once a fetch is in-flight or already resolved.
        if update.isPlaying, !update.isAd, self.currentVideo != nil {
            self.startStoryboardSpecRefreshIfNeeded()
        }
    }

    private func followPageDriftIfNeeded(_ update: PlaybackUpdate) {
        // Track SPA drift: if the page moved to a different video, follow it
        // so the controls stay truthful.
        guard !update.isAd,
              let videoId = update.videoId,
              let current = self.currentVideo,
              videoId != current.videoId,
              !self.isAutoplayTransitionPending
              || (update.hasReadyMedia && update.boundVideoId == videoId)
        else { return }

        self.beginYouTubePlaybackIntent(
            issuedAtMilliseconds: update.eventIssuedAtMilliseconds
        )
        self.logger.info("YouTubePlayer: page drifted to a different video, following")
        let shouldRepointDriftedVideo = self.pendingPausedIdentityReloadVideoId != nil
        let driftedContentProgress: Double? = if !update.isAd,
                                                 update.hasReadyMedia,
                                                 update.boundVideoId == videoId
        {
            update.progress
        } else {
            nil
        }
        let driftedIsLive = update.hasReadyMedia
            && update.boundVideoId == videoId
            && update.isLive
        self.resetPerVideoState()
        self.currentMediaIsLive = driftedIsLive
        self.isLiveSeekable = driftedIsLive && update.isLiveDvr
        self.currentVideo = YouTubeVideo(
            videoId: videoId,
            title: update.title ?? current.title,
            channelName: current.channelName,
            channelId: current.channelId,
            isLive: driftedIsLive
        )
        // The reset above still saw the outgoing video.
        self.applyGuestVideoState()
        let readyMediaBelongsToDriftedVideo = update.hasReadyMedia
            && !update.hasMediaError
            && update.boundVideoId == videoId
        if !readyMediaBelongsToDriftedVideo {
            // The previous timeout was keyed to the outgoing video. Start a
            // fresh bound for the drifted document so an empty replacement
            // cannot strand loading indefinitely.
            self.beginPlaybackLoading()
        }
        if let driftedContentProgress {
            self.lastNonAdContentProgress = driftedContentProgress
            self.lastNonAdContentVideoId = videoId
        }
        // The page autoplayed/navigated to a new video (e.g. in the floating
        // window) — the prior video concluded and a new watch began. Signal
        // the conclusion (unless it already finished, to avoid double-bumping
        // a natural end that auto-advances), then mark the new video as a
        // fresh, unconcluded watch.
        self.signalWatchConclusion()
        self.watchActivityGeneration += 1
        self.currentWatchConcluded = false
        YouTubeWatchWebView.shared.currentVideoId = videoId
        if shouldRepointDriftedVideo {
            self.reloadCurrentVideoForIdentitySwitch()
        }
    }

    private func recordReadyContentProgressIfPossible(_ update: PlaybackUpdate) {
        // Record only a ready physical-media clock owned by the now-current
        // video. Page metadata can lead the actual element during SPA drift.
        if !update.isAd,
           update.hasReadyMedia,
           let boundVideoId = update.boundVideoId,
           boundVideoId == self.currentVideo?.videoId
        {
            self.lastNonAdContentProgress = update.progress
            self.lastNonAdContentVideoId = boundVideoId
        }
    }

    private func updateCurrentVideoLiveness(_ isLive: Bool, videoId: String?) {
        guard let videoId,
              let current = self.currentVideo,
              current.videoId == videoId,
              current.isLive != isLive
        else { return }
        self.currentVideo = YouTubeVideo(
            videoId: current.videoId,
            title: current.title,
            channelName: current.channelName,
            channelId: current.channelId,
            lengthText: current.lengthText,
            viewCountText: current.viewCountText,
            publishedText: current.publishedText,
            thumbnailURL: current.thumbnailURL,
            isLive: isLive,
            isShort: current.isShort,
            watchedPercent: current.watchedPercent
        )
    }

    /// A play the user started in the page, with input after Specto's last
    /// pause (from its controls, or a hold such as a deferred reload), lifts
    /// that pause, like the play button.
    /// Otherwise the pause took back every play the page started, so a click
    /// on the video played it for a frame and paused it again. A play from
    /// input before that pause stays paused: the page catching up, or the
    /// page playing again on the strength of an older click. The page is already
    /// playing, and this update confirms it; the rest of the update handles
    /// it as any playback the page starts (music yields, a pending reload
    /// runs).
    private func resumeForUserStartedPagePlayback(_ update: PlaybackUpdate) {
        guard update.isPlaying,
              self.isExplicitPauseIntentActive,
              self.currentVideo != nil,
              let inputAt = update.userPlayInputAtMilliseconds,
              Self.isUserPlay(
                  inputAt: inputAt,
                  after: max(self.youtubePlaybackIntentIssuedAtMilliseconds, self.explicitPauseIntentActivatedAtMilliseconds),
                  now: Date().timeIntervalSince1970 * 1000
              )
        else { return }
        self.beginYouTubePlaybackIntent(issuedAtMilliseconds: inputAt)
        self.autoplayRecoveryRequestGeneration &+= 1
        self.desiredPlaybackIntent = .playing
        self.isExplicitPauseIntentActive = false
        self.isAwaitingResumeConfirmation = false
        self.hasObservedPausedMedia = false
        self.restoredPageTarget = nil
        self.unsilencePageIfNeeded()
    }

    /// Whether the user input at `inputAt` that started a play in the page
    /// came after Specto's last play or pause command, issued at
    /// `lastCommandAt`. The page reads the same clock as Specto, so input
    /// from later than `now` isn't real and doesn't count.
    nonisolated static func isUserPlay(inputAt: Double, after lastCommandAt: Double, now: Double) -> Bool {
        inputAt.isFinite && inputAt > lastCommandAt && inputAt <= now
    }

    private func reconciledPlayingState(for update: PlaybackUpdate) -> (
        isPlaying: Bool,
        wasSuppressed: Bool
    ) {
        // Specto's native controls own explicit pause/resume intent. Web playback
        // samples may acknowledge the pause, but cannot revoke it; only a native
        // resume/new-watch action clears `isExplicitPauseIntentActive`.
        let isSuppressed = update.isPlaying
            && self.isExplicitPauseIntentActive
        return (update.isPlaying && !isSuppressed, isSuppressed)
    }

    private func reconcileObservedPauseIntent(_ update: PlaybackUpdate) {
        guard !update.isPlaying,
              !self.isExplicitPauseIntentActive,
              !self.isAwaitingResumeConfirmation,
              !self.isPlaybackLoading,
              update.hasReadyMedia,
              !update.isAd,
              self.isPlaying
        else { return }
        self.desiredPlaybackIntent = .paused
    }

    private func deferredIdentityReloadResumeProgress(for update: PlaybackUpdate) -> Double? {
        let currentVideoId = self.currentVideo?.videoId
        if !update.isAd,
           update.hasReadyMedia,
           update.boundVideoId == currentVideoId,
           update.progress > 0
        {
            return update.progress
        }
        guard self.lastNonAdContentVideoId == currentVideoId,
              self.lastNonAdContentProgress > 0
        else { return nil }
        return self.lastNonAdContentProgress
    }

    private func acknowledgeExplicitStartTarget(with update: PlaybackUpdate) {
        guard !update.isAd,
              let target = self.pendingExplicitStartTarget,
              (update.pendingSeekVideoId ?? update.videoId) == target.videoId
        else { return }
        guard update.didApplyPendingSeek else { return }
        self.pendingExplicitStartTarget = nil
    }

    private func acknowledgePendingUserSeek(with update: PlaybackUpdate) {
        guard update.didApplyPendingSeek,
              let pendingUserSeekTarget = self.pendingUserSeekTarget,
              update.pendingSeekVideoId == pendingUserSeekTarget.videoId,
              let appliedTarget = update.pendingSeekTarget,
              abs(appliedTarget - pendingUserSeekTarget.seconds) < 0.001
        else { return }
        self.pendingUserSeekTarget = nil
    }

    /// Handles natural video completion.
    @discardableResult
    func handleVideoEnded(
        videoId: String?,
        playbackOccurrence: YouTubePlaybackOccurrence? = nil,
        eventIssuedAtMilliseconds: Double? = nil,
        isNativeTerminal: Bool = false
    ) -> Bool {
        self.logger.info("YouTubePlayer: video ended")
        // Ignore an ended event that is not for the CURRENT content watch:
        //   - a late `VIDEO_ENDED` for the previous video arriving after a skip
        //     or SPA drift already made another video current (stale id), and
        //   - an ad's video element firing `VIDEO_ENDED` while an ad is showing.
        // Either would wrongly mark the active watch concluded and dedupe its
        // real conclusion. When the bridge supplies no id we fall back to the
        // current video (the common floating-window finish).
        let isStaleId = videoId != nil && videoId != self.currentVideo?.videoId
        guard !isStaleId, !self.isShowingAd else {
            self.logger.debug("YouTubePlayer: ignoring ended event (stale id or ad)")
            return false
        }
        if !isNativeTerminal, let eventIssuedAtMilliseconds {
            if Self.isEndEventStale(
                eventIssuedAtMilliseconds: eventIssuedAtMilliseconds,
                lastResumeIssuedAtMilliseconds: self.youtubePlaybackIntentIssuedAtMilliseconds
            ) {
                return false
            }
            if let lastResumeIssuedAtMilliseconds = self.lastResumeIssuedAtMilliseconds,
               Self.isEndEventStale(
                   eventIssuedAtMilliseconds: eventIssuedAtMilliseconds,
                   lastResumeIssuedAtMilliseconds: lastResumeIssuedAtMilliseconds
               )
            {
                return false
            }
        }
        guard self.claimEndedPlaybackOccurrence(
            playbackOccurrence,
            isNativeTerminal: isNativeTerminal
        ) else {
            self.logger.debug("YouTubePlayer: ignoring ended event for stale playback occurrence")
            return false
        }
        if !isNativeTerminal, let eventIssuedAtMilliseconds {
            self.beginYouTubePlaybackIntent(
                issuedAtMilliseconds: eventIssuedAtMilliseconds
            )
        }
        self.isPlaying = false
        self.desiredPlaybackIntent = .paused
        self.isAwaitingResumeConfirmation = false
        self.lastResumeIssuedAtMilliseconds = nil
        self.pendingExplicitStartTarget = nil
        self.pendingUserSeekTarget = nil
        self.finishPlaybackLoading()
        // A finish changes watch history (the video crosses into "finished"), so
        // signal it — this lets Home drop a just-finished video from Continue
        // Watching even when the video ended in the floating window while the
        // user was already sitting on Home (no navigation fires).
        if self.signalWatchConclusion() {
            self.watchActivityGeneration += 1
            self.onVideoEnded?(videoId)
        }
        if !self.playQueueAfterFinish(of: videoId) {
            self.startAutoplayIfEnabled()
        }
        return true
    }

    nonisolated static func isEndEventStale(
        eventIssuedAtMilliseconds: Double,
        lastResumeIssuedAtMilliseconds: Double
    ) -> Bool {
        // Bridge timestamps are whole milliseconds while native intent timestamps can be
        // fractional. Equality is ambiguous, so occurrence/generation ownership handles it.
        floor(eventIssuedAtMilliseconds) < floor(lastResumeIssuedAtMilliseconds)
    }

    /// Marks the CURRENT watch as concluded with resume state to reflect and
    /// advances `watchConclusionGeneration` — de-duplicated, so a watch is only
    /// signalled once no matter how many conclusion paths fire for it (a natural
    /// finish followed by an auto-advance drift or a window close would otherwise
    /// double-bump and make Home cancel/restart the refresh the first conclusion
    /// scheduled). Does NOT touch `watchActivityGeneration`: callers bump that
    /// once per watch-state transition (a skip/drift bumps it for the new watch;
    /// a finish/stop bumps it here). Callers that begin a NEW watch (`advance`,
    /// drift) clear `currentWatchConcluded` afterward so the next watch can
    /// signal.
    @discardableResult
    private func signalWatchConclusion() -> Bool {
        guard !self.currentWatchConcluded else { return false }
        self.watchConclusionGeneration += 1
        self.currentWatchConcluded = true
        return true
    }

    func acceptsPlaybackOccurrence(_ occurrence: YouTubePlaybackOccurrence?) -> Bool {
        guard let occurrence else { return true }
        if let lastEndedPlaybackOccurrence,
           !Self.isPlaybackOccurrence(occurrence, newerThan: lastEndedPlaybackOccurrence)
        {
            return false
        }
        guard let currentPlaybackOccurrence else { return true }
        return Self.isPlaybackOccurrence(
            occurrence,
            newerThanOrEqualTo: currentPlaybackOccurrence
        )
    }

    private func bindPlaybackOccurrence(_ occurrence: YouTubePlaybackOccurrence?) {
        guard let occurrence else { return }
        self.currentPlaybackOccurrence = occurrence
    }

    private func claimEndedPlaybackOccurrence(
        _ occurrence: YouTubePlaybackOccurrence?,
        isNativeTerminal: Bool
    ) -> Bool {
        let isResumedNativeTerminal = isNativeTerminal
            && self.currentWatchConcluded
            && self.lastResumeIssuedAtMilliseconds != nil
        guard let occurrence = occurrence ?? self.currentPlaybackOccurrence else {
            // Legacy/test callers without a bridge occurrence remain protected by
            // the watch-level conclusion latch.
            if isResumedNativeTerminal {
                self.currentWatchConcluded = false
                return true
            }
            return !self.currentWatchConcluded
        }
        if let lastEndedPlaybackOccurrence,
           !Self.isPlaybackOccurrence(occurrence, newerThan: lastEndedPlaybackOccurrence)
        {
            guard isResumedNativeTerminal,
                  occurrence == self.currentPlaybackOccurrence
            else { return false }
            self.currentWatchConcluded = false
            return true
        }
        let isNewerThanCurrent = self.currentPlaybackOccurrence.map {
            Self.isPlaybackOccurrence(occurrence, newerThan: $0)
        } ?? true
        if let currentPlaybackOccurrence {
            guard Self.isPlaybackOccurrence(
                occurrence,
                newerThanOrEqualTo: currentPlaybackOccurrence
            ) else { return false }
        }
        if isResumedNativeTerminal || (isNewerThanCurrent && self.currentWatchConcluded) {
            self.currentWatchConcluded = false
        }
        self.currentPlaybackOccurrence = occurrence
        self.lastEndedPlaybackOccurrence = occurrence
        return true
    }

    private func resetPlaybackOccurrenceState() {
        self.currentPlaybackOccurrence = nil
        self.lastEndedPlaybackOccurrence = nil
        self.lastResumeIssuedAtMilliseconds = nil
    }

    private static func isPlaybackOccurrence(
        _ occurrence: YouTubePlaybackOccurrence,
        newerThanOrEqualTo other: YouTubePlaybackOccurrence
    ) -> Bool {
        if occurrence.documentGeneration != other.documentGeneration {
            return occurrence.documentGeneration > other.documentGeneration
        }
        return occurrence.mediaGeneration >= other.mediaGeneration
    }

    private static func isPlaybackOccurrence(
        _ occurrence: YouTubePlaybackOccurrence,
        newerThan other: YouTubePlaybackOccurrence
    ) -> Bool {
        if occurrence.documentGeneration != other.documentGeneration {
            return occurrence.documentGeneration > other.documentGeneration
        }
        return occurrence.mediaGeneration > other.mediaGeneration
    }
}

// MARK: - Audio Tracks & Playback Speed

extension YouTubePlayerService {
    /// Reads the current video's audio tracks, active track, and speeds, and
    /// re-applies the session's chosen speed when the player came up at a
    /// different one. Runs once real content plays, since a preroll ad reports
    /// its own track and speed, and retries briefly while the player reports
    /// no audio tracks (its audio module may not be ready yet; every video has
    /// at least its original track).
    func refreshAudioAndSpeedOptions() async {
        let session = self.audioReadSession
        for attempt in 0 ..< 3 {
            let selectionRevision = self.audioSelectionRevision
            let audioTracks = await self.playbackController.availableAudioTracks()
            let activeAudioTrackID = await self.playbackController.currentAudioTrackID()
            let rates = await self.playbackController.availablePlaybackRates()
            let currentRate = await self.playbackController.currentPlaybackRate()
            // A reset since the read began, even for the same video, means
            // the reply describes a player that's gone.
            guard session == self.audioReadSession else { return }

            self.audioTracks = audioTracks
            // A selection made while this read was in flight is newer.
            if selectionRevision == self.audioSelectionRevision {
                self.activeAudioTrackID = activeAudioTrackID
            }
            self.playbackRates = rates
            if let currentRate, currentRate != self.playbackRate {
                self.playbackController.setPlaybackRate(self.playbackRate)
            }

            if !audioTracks.isEmpty, activeAudioTrackID != nil {
                self.applyChannelAudioPreferenceIfNeeded()
                return
            }
            if attempt == 2 {
                return
            }
            try? await Task.sleep(for: .milliseconds(1500))
        }
    }

    private func invalidateAudioTrackRead() {
        self.audioTracks = []
        self.activeAudioTrackID = nil
        self.audioOptionsVideoId = nil
        self.audioReadSession &+= 1
    }

    /// Selects a caption track (nil turns captions off).
    func selectCaptionTrack(languageCode: String?) {
        self.switchCaptionTrack(to: languageCode)
    }

    /// Switches caption tracks (nil turns captions off).
    func switchCaptionTrack(to languageCode: String?) {
        self.activeCaptionLanguageCode = languageCode
        self.captionSelectionHeldUntil = Date().addingTimeInterval(Self.captionSelectionHold)
        self.playbackController.setCaptionTrack(languageCode: languageCode)
    }

    /// Selects a playback quality level.
    func selectQuality(_ level: String) {
        self.currentQuality = level
        self.userPinnedQuality = level == "auto" ? nil : level
        self.playbackController.setQualityLevel(level)
    }

    /// Switches the current video to an audio track (original or a dub).
    func selectAudioTrack(id: String) {
        self.switchAudioTrack(to: id)
    }

    /// Switches audio tracks: the user's pick and a channel's saved choice
    /// both go through here. False when the video has no such track or an ad
    /// is playing.
    @discardableResult
    func switchAudioTrack(to id: String) -> Bool {
        guard !self.isShowingAd, self.audioTracks.contains(where: { $0.id == id }) else { return false }
        self.audioSelectionRevision &+= 1
        self.activeAudioTrackID = id
        self.playbackController.setAudioTrack(id: id)
        return true
    }

    /// Sets the playback speed for this and later videos in the session.
    func selectPlaybackRate(_ rate: Double) {
        guard rate.isFinite, rate > 0 else { return }
        self.playbackRate = rate
        if self.currentVideo != nil {
            self.playbackController.setPlaybackRate(rate)
        }
    }

    /// Speeds to offer: the player's list, or a standard set before it loads,
    /// always including the speed currently selected.
    var playbackRateOptions: [Double] {
        var rates = self.playbackRates.isEmpty ? YouTubePlaybackRate.fallbackRates : self.playbackRates
        if !rates.contains(self.playbackRate) {
            rates.append(self.playbackRate)
            rates.sort()
        }
        return rates
    }
}

// MARK: - YouTubeWatchDetails

/// What a watch page loaded about its video for the player bar: the channel,
/// with its avatar and subscriber count, and the view count and upload date.
struct YouTubeWatchDetails: Equatable {
    let channel: YouTubeChannel?
    let viewCountText: String?
    let publishedText: String?
}

// MARK: - Current Details

extension YouTubePlayerService {
    private var currentDetails: YouTubeWatchDetails? {
        guard let loadedDetails, loadedDetails.videoId == self.currentVideo?.videoId else { return nil }
        return loadedDetails.details
    }

    /// The current video's channel, with its avatar, from its watch page.
    /// Nil until that page has loaded.
    var currentChannel: YouTubeChannel? {
        self.currentDetails?.channel
    }

    /// The current video's view count: the watch page's, else the card's.
    var currentViewCountText: String? {
        self.currentDetails?.viewCountText ?? self.currentVideo?.viewCountText
    }

    /// When the current video was uploaded: the watch page's, else the card's.
    var currentPublishedText: String? {
        self.currentDetails?.publishedText ?? self.currentVideo?.publishedText
    }

    /// The title a video opened from a link has until its watch page loads
    /// (ADR-0059).
    nonisolated static var linkPlaceholderTitle: String {
        YouTubeVideo.linkPlaceholderTitle
    }

    /// Gives the current video its watch page's title when it started with
    /// the link placeholder, so the player bar, Now Playing and Discord show
    /// the real one. A title from a video card stays.
    func adoptLoadedTitle(_ title: String?, videoId: String) {
        guard let title, !title.isEmpty,
              let current = self.currentVideo,
              current.videoId == videoId,
              current.title == Self.linkPlaceholderTitle
        else { return }
        self.currentVideo = YouTubeVideo(
            videoId: current.videoId,
            title: title,
            channelName: current.channelName,
            channelId: current.channelId,
            lengthText: current.lengthText,
            viewCountText: current.viewCountText,
            publishedText: current.publishedText,
            thumbnailURL: current.thumbnailURL,
            isLive: current.isLive,
            isShort: current.isShort,
            watchedPercent: current.watchedPercent
        )
    }

    /// Supplies what the current video's watch page loaded.
    func setCurrentDetails(_ details: YouTubeWatchDetails?) {
        guard let videoId = self.currentVideo?.videoId else {
            self.loadedDetails = nil
            return
        }
        self.loadedDetails = details.map { (videoId, $0) }
        // The channel may arrive after the tracks did.
        self.applyChannelCaptionPreferenceIfNeeded()
        self.applyChannelAudioPreferenceIfNeeded()
    }
}

// MARK: - YouTubePlayerService + UnloadablePlayerPage

extension YouTubePlayerService: UnloadablePlayerPage {
    var isPlayingForPageUnload: Bool {
        self.isPlaying
    }

    /// Whether the paused video's page can be freed now: paused for good,
    /// with nothing loading, and off screen.
    var canUnloadPausedPage: Bool {
        guard self.currentVideo != nil,
              !self.isPageUnloaded,
              self.playbackController.hasLoadedPage,
              !self.isPlaying,
              self.desiredPlaybackIntent == .paused,
              !self.isAwaitingResumeConfirmation,
              !self.isPlaybackLoading,
              !self.isIdentityReloadInFlight,
              !self.isAutoplayTransitionPending,
              self.autoplayPendingVideo == nil,
              !self.isShowingAd,
              !self.isInSystemPictureInPicture
        else { return false }
        return Self.isSurfaceOffScreen(
            location: self.surfaceLocation,
            isSurfaceOnScreen: self.playbackController.isSurfaceOnScreen
        )
    }

    /// Whether the paused video shows nowhere. The floating window always
    /// counts as on screen, even minimized: it's the video's own window. The
    /// watch page and the player bar's slot (ADR-0073) count while they're
    /// in a visible window.
    nonisolated static func isSurfaceOffScreen(location: SurfaceLocation, isSurfaceOnScreen: Bool) -> Bool {
        switch location {
        case .floating:
            false
        case .none, .inline, .playerBar:
            !isSurfaceOnScreen
        }
    }

    /// Frees the paused video's page, keeping the video, its position and
    /// its paused state: the deferred reload an account switch uses brings
    /// it back where it was when it's played.
    func unloadPausedPage() {
        guard self.canUnloadPausedPage, let currentVideo = self.currentVideo else { return }
        self.logger.info("Freeing the paused video page")
        if self.pendingPausedIdentityReloadVideoId != currentVideo.videoId {
            self.pendingPausedIdentityReloadVideoId = currentVideo.videoId
            self.pendingPausedIdentityReloadResumeAt = self.interruptionResumeAt(for: currentVideo.videoId)
            self.userUpdatedPendingPausedIdentityReloadSeek = false
        }
        self.pausedIdentityReloadAwaitingFirstUpdate = false
        self.isPageSilencedUntilResume = false
        self.restoredPageTarget = nil
        self.isPageUnloaded = true
        self.playbackController.tearDown()
    }

    /// Shows a freed video again, still paused where it was: opening its
    /// watch page, or its surface coming back on screen, loads the page
    /// silent at the saved position, and the pause it starts with holds.
    func restoreUnloadedPageForDisplay() {
        guard self.isPageUnloaded,
              let currentVideo = self.currentVideo,
              self.desiredPlaybackIntent == .paused
        else { return }
        let resumeAt = self.pendingPausedIdentityReloadVideoId == currentVideo.videoId
            ? self.pendingPausedIdentityReloadResumeAt
            : nil
        self.logger.info("Showing the freed video again, paused")
        // Native pause intent stops YouTube's autoplay of the new page.
        self.activateExplicitPauseIntent()
        self.isPageSilencedUntilResume = true
        self.restoredPageTarget = resumeAt.map {
            PendingUserSeekTarget(videoId: currentVideo.videoId, seconds: $0)
        }
        // The deferred reload stays until the new page reports, so a play
        // before then loads the video again, audibly.
        self.pausedIdentityReloadAwaitingFirstUpdate = true
        self.preparePlaybackController()
        self.invalidateAudioTrackRead()
        self.playbackController.reloadVideoSilently(videoId: currentVideo.videoId, resumeAt: resumeAt)
    }

    /// Creates the page on demand: a page exists again from here on.
    private func preparePlaybackController() {
        self.isPageUnloaded = false
        self.playbackController.prepare(
            webKitManager: self.webKitManager,
            playerService: self,
            usesCookieFreeDataStore: self.usesCookieFreePlaybackDataStore
        )
    }

    /// Makes a silent page audible as the user plays it.
    private func unsilencePageIfNeeded() {
        guard self.isPageSilencedUntilResume else { return }
        self.isPageSilencedUntilResume = false
        self.playbackController.setVolume(self.volume)
    }

    /// Whether a freed video shown again keeps its saved position on the
    /// seek bar for this update: paused content that hasn't reached it yet.
    private func holdsRestoredPagePosition(for update: PlaybackUpdate, effectiveIsPlaying: Bool) -> Bool {
        guard let target = self.restoredPageTarget else { return false }
        guard target.videoId == self.currentVideo?.videoId,
              !effectiveIsPlaying,
              !update.isAd
        else {
            self.restoredPageTarget = nil
            return false
        }
        let reachedTarget = update.hasReadyMedia && abs(update.progress - target.seconds) < 1
        if update.didApplyPendingSeek || update.didFailPendingSeek || reachedTarget {
            self.restoredPageTarget = nil
            return false
        }
        return true
    }
}

// MARK: - Reloading

extension YouTubePlayerService {
    /// Loads the playing video's watch document again where it was, as a
    /// browser's reload does: the toolbar's Refresh on the watch page brings a
    /// stuck or broken player back. A live stream rejoins the broadcast. The
    /// video stays where it is (inline or popped out); a paused one reloads
    /// when it's resumed instead of starting now.
    func reloadCurrentVideo() {
        guard let video = self.currentVideo else { return }
        let isLive = video.isLive || self.currentMediaIsLive
        let resumeAt = isLive ? nil : self.interruptionResumeAt(for: video.videoId)
        guard self.desiredPlaybackIntent == .playing else {
            self.pendingPausedIdentityReloadVideoId = video.videoId
            self.pendingPausedIdentityReloadResumeAt = resumeAt
            self.userUpdatedPendingPausedIdentityReloadSeek = false
            return
        }
        self.play(
            video: video,
            usesCookieFreeDataStore: self.usesCookieFreePlaybackDataStore,
            startAt: resumeAt,
            forceReload: true,
            keepsSurfaceLocation: true
        )
    }
}

// MARK: - Surface Placement

extension YouTubePlayerService {
    /// Moves the surface to the floating video window.
    func popOutToWindow() {
        guard self.currentVideo != nil else { return }
        self.logger.info("YouTubePlayer: pop out to floating window")
        self.surfaceLocation = .floating
    }

    /// Docks the surface back into the inline watch view.
    func dockInline() {
        guard self.currentVideo != nil else { return }
        self.logger.info("YouTubePlayer: dock inline")
        self.surfaceLocation = .inline
    }

    /// Moves the surface into the YouTube player bar's leading slot, where it
    /// keeps playing while the user browses (ADR-0073).
    func dockInPlayerBar() {
        guard self.currentVideo != nil else { return }
        self.logger.info("YouTubePlayer: dock in player bar")
        self.surfaceLocation = .playerBar
    }

    /// The floating window asked to dock the video back into the app.
    func requestPopIn() {
        guard self.surfaceLocation == .floating else { return }
        self.returnToWatchPage()
    }

    /// Takes the video from the floating window or the player bar back to its
    /// watch page: YouTubeContentView adopts the watch view that's open for
    /// it, or opens one, and consumes the request.
    func returnToWatchPage() {
        guard self.surfaceLocation == .floating || self.surfaceLocation == .playerBar,
              let video = self.currentVideo
        else { return }
        self.popInRequest = video
    }

    /// Marks the pop-in request as handled.
    func consumePopInRequest() {
        self.popInRequest = nil
    }

    /// Marks the skip navigation request as handled.
    func consumeSkipNavigationRequest() {
        self.skipNavigationRequest = nil
    }
}

// MARK: - Chapters

extension YouTubePlayerService {
    /// Supplies chapter navigation markers for the current video.
    func setChapters(_ chapters: [YouTubeChapter]) {
        guard let currentId = self.currentVideo?.videoId else {
            self.chapters = []
            return
        }
        self.chapters = chapters.filter { $0.videoId == nil || $0.videoId == currentId }
    }
}

// MARK: - Start Positions

extension YouTubePlayerService {
    nonisolated static func normalizedExplicitStartAt(_ seconds: Double?) -> Double? {
        guard let seconds, seconds.isFinite, seconds >= 0 else { return nil }
        return seconds
    }

    /// Where a video the Guest left partway resumes, as YouTube does for an
    /// account (ADR-0069). Nil for a Google account.
    func guestResumePosition(videoId: String) -> Double? {
        Self.normalizedExplicitStartAt(self.youtubeClient?.guestVideoState(videoId: videoId)?.resumePosition)
    }

    /// Loads `videoId` in the prepared controller, starting at `seconds` when
    /// there is a start.
    private func loadVideo(videoId: String, resumeAt seconds: Double?) {
        guard let seconds else {
            self.playbackController.loadVideo(videoId: videoId)
            return
        }
        self.pendingExplicitStartTarget = ExplicitStartTarget(videoId: videoId, seconds: seconds)
        self.playbackController.reloadVideo(videoId: videoId, resumeAt: seconds)
    }
}
