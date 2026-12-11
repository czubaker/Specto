import Foundation
import Testing
import WebKit
@testable import Specto

// MARK: - FakePlayerPage

@MainActor
private final class FakePlayerPage: UnloadablePlayerPage {
    var isPlayingForPageUnload = false
    var canUnloadPausedPage = false
    private(set) var unloadCount = 0

    func unloadPausedPage() {
        self.unloadCount += 1
        self.canUnloadPausedPage = false
    }
}

// MARK: - ManualSleeper

/// Holds the unloader's periodic check until the test lets it run.
@MainActor
private final class ManualSleeper {
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var waiterCount: Int {
        self.waiters.count
    }

    func sleep(_: Duration) async {
        await withCheckedContinuation { self.waiters.append($0) }
    }

    func wakeAll() {
        let waiters = self.waiters
        self.waiters.removeAll()
        waiters.forEach { $0.resume() }
    }
}

// MARK: - PausedPlayerUnloaderTests

@Suite("Paused player unloader", .serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct PausedPlayerUnloaderTests {
    private let music = FakePlayerPage()
    private let video = FakePlayerPage()
    private let start = ContinuousClock.now

    private func makeUnloader(
        delay: Duration = .seconds(180),
        sleeper: ManualSleeper = ManualSleeper()
    ) -> PausedPlayerUnloader {
        PausedPlayerUnloader(
            music: self.music,
            video: self.video,
            delay: delay,
            sleep: { await sleeper.sleep($0) }
        )
    }

    @Test("Only the paused player's page is freed, and only while the other one plays")
    func pageToUnloadFollowsTheOtherPlayer() {
        #expect(PausedPlayerUnloader.pageToUnload(
            isMusicPlaying: true, isVideoPlaying: false, canUnloadMusic: false, canUnloadVideo: true
        ) == .video)
        #expect(PausedPlayerUnloader.pageToUnload(
            isMusicPlaying: false, isVideoPlaying: true, canUnloadMusic: true, canUnloadVideo: false
        ) == .music)
        // Nothing plays: either could be about to resume.
        #expect(PausedPlayerUnloader.pageToUnload(
            isMusicPlaying: false, isVideoPlaying: false, canUnloadMusic: true, canUnloadVideo: true
        ) == nil)
        // The paused page can't go (on screen, loading, AirPlay...).
        #expect(PausedPlayerUnloader.pageToUnload(
            isMusicPlaying: true, isVideoPlaying: false, canUnloadMusic: true, canUnloadVideo: false
        ) == nil)
        #expect(PausedPlayerUnloader.pageToUnload(
            isMusicPlaying: true, isVideoPlaying: true, canUnloadMusic: true, canUnloadVideo: true
        ) == nil)
    }

    @Test("The paused page goes only after the other player has played for the whole delay")
    func unloadsAfterTheDelay() {
        let unloader = self.makeUnloader()
        defer { unloader.cancel() }
        self.music.isPlayingForPageUnload = true
        self.video.canUnloadPausedPage = true

        unloader.evaluate(now: self.start)
        #expect(unloader.candidate == .video)
        unloader.evaluate(now: self.start + .seconds(179))
        #expect(self.video.unloadCount == 0)

        unloader.evaluate(now: self.start + .seconds(180))
        #expect(self.video.unloadCount == 1)
        #expect(self.music.unloadCount == 0)
        #expect(unloader.candidate == nil)
    }

    @Test("The countdown starts again when the paused page comes back on screen")
    func countdownRestartsAfterTheGuardBlocks() {
        let unloader = self.makeUnloader()
        defer { unloader.cancel() }
        self.video.isPlayingForPageUnload = true
        self.music.canUnloadPausedPage = true
        unloader.evaluate(now: self.start)

        // The music video window opens: the page shows, so it stays.
        self.music.canUnloadPausedPage = false
        unloader.evaluate(now: self.start + .seconds(100))
        #expect(unloader.candidate == nil)

        self.music.canUnloadPausedPage = true
        unloader.evaluate(now: self.start + .seconds(150))
        unloader.evaluate(now: self.start + .seconds(200))
        #expect(self.music.unloadCount == 0)

        unloader.evaluate(now: self.start + .seconds(330))
        #expect(self.music.unloadCount == 1)
    }

    @Test("A pause of the other player resets the countdown")
    func otherPlayerPausingResetsTheCountdown() {
        let unloader = self.makeUnloader()
        defer { unloader.cancel() }
        self.music.isPlayingForPageUnload = true
        self.video.canUnloadPausedPage = true
        unloader.evaluate(now: self.start)

        self.music.isPlayingForPageUnload = false
        unloader.evaluate(now: self.start + .seconds(170))
        self.music.isPlayingForPageUnload = true
        unloader.evaluate(now: self.start + .seconds(175))
        unloader.evaluate(now: self.start + .seconds(300))
        #expect(self.video.unloadCount == 0)

        unloader.evaluate(now: self.start + .seconds(355))
        #expect(self.video.unloadCount == 1)
    }

    @Test("The periodic check frees the page with no other event, and stops when nothing plays")
    func periodicCheckRunsWhilePlaying() async {
        let sleeper = ManualSleeper()
        let unloader = self.makeUnloader(delay: .zero, sleeper: sleeper)
        defer { unloader.cancel() }
        self.music.isPlayingForPageUnload = true

        // Nothing to free yet, but music plays: the check waits.
        unloader.evaluate()
        for _ in 0 ..< 100 where sleeper.waiterCount == 0 {
            await Task.yield()
        }
        #expect(sleeper.waiterCount == 1)

        // The video's window is hidden, which sends no event.
        self.video.canUnloadPausedPage = true
        sleeper.wakeAll()
        for _ in 0 ..< 100 where self.video.unloadCount == 0 {
            await Task.yield()
        }
        #expect(self.video.unloadCount == 1)

        self.music.isPlayingForPageUnload = false
        unloader.evaluate()
        sleeper.wakeAll()
        for _ in 0 ..< 20 {
            await Task.yield()
        }
        #expect(sleeper.waiterCount == 0)
    }
}

// MARK: - VideoPageUnloadTests

@Suite("Freeing the paused video page", .serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct VideoPageUnloadTests {
    private let controller = MockYouTubeWatchPlaybackController()
    private let sut: YouTubePlayerService
    private let video = MockYouTubeClient.makeVideo(videoId: "abc")

    init() {
        self.sut = YouTubePlayerService(
            playbackController: self.controller,
            leaveVideoBehavior: { .shrinkIntoPlayerBar }
        )
    }

    /// A video that played to 42 s, then paused as music started.
    private func pauseVideoAt42() {
        self.sut.play(video: self.video)
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 42,
            duration: 300,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))
        self.sut.pause()
        self.sut.updatePlaybackState(.init(
            isPlaying: false,
            progress: 42,
            duration: 300,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))
    }

    @Test("The floating window always counts as on screen; the page and the bar's slot while visible")
    func onScreenGuardByLocation() {
        #expect(!YouTubePlayerService.isSurfaceOffScreen(location: .floating, isSurfaceOnScreen: false))
        #expect(!YouTubePlayerService.isSurfaceOffScreen(location: .inline, isSurfaceOnScreen: true))
        #expect(!YouTubePlayerService.isSurfaceOffScreen(location: .playerBar, isSurfaceOnScreen: true))
        #expect(YouTubePlayerService.isSurfaceOffScreen(location: .inline, isSurfaceOnScreen: false))
        #expect(YouTubePlayerService.isSurfaceOffScreen(location: .playerBar, isSurfaceOnScreen: false))
    }

    @Test("A paused video's page can go only while its surface is off screen")
    func pausedVideoOnScreenStays() {
        self.pauseVideoAt42()

        self.controller.isSurfaceOnScreen = true
        #expect(!self.sut.canUnloadPausedPage)
        self.controller.isSurfaceOnScreen = false
        #expect(self.sut.canUnloadPausedPage)

        self.sut.popOutToWindow()
        #expect(!self.sut.canUnloadPausedPage)

        self.sut.dockInPlayerBar()
        #expect(self.sut.canUnloadPausedPage)
        self.controller.isSurfaceOnScreen = true
        #expect(!self.sut.canUnloadPausedPage)
    }

    @Test("A playing or loading video keeps its page")
    func playingVideoStays() {
        self.sut.play(video: self.video)
        #expect(!self.sut.canUnloadPausedPage)

        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 5,
            duration: 300,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))
        #expect(!self.sut.canUnloadPausedPage)
    }

    @Test("Freeing the page keeps the video paused where it was")
    func unloadKeepsPausedState() {
        self.pauseVideoAt42()
        self.sut.dockInPlayerBar()

        self.sut.unloadPausedPage()

        #expect(self.controller.tearDownCount == 1)
        #expect(self.sut.isPageUnloaded)
        #expect(self.sut.currentVideo?.videoId == "abc")
        #expect(self.sut.progress == 42)
        #expect(self.sut.duration == 300)
        #expect(!self.sut.isPlaying)
        #expect(self.sut.surfaceLocation == .playerBar)
        #expect(!self.sut.canUnloadPausedPage)
    }

    @Test("Play loads a freed video again at its saved position")
    func playReloadsAtSavedPosition() {
        self.pauseVideoAt42()
        self.sut.unloadPausedPage()
        let preparesBefore = self.controller.prepareCount
        var willStartCount = 0
        self.sut.playbackWillStart = { willStartCount += 1 }

        self.sut.resume()

        #expect(self.controller.reloadedVideoIds == ["abc"])
        #expect(self.controller.reloadResumeSeconds == [42])
        #expect(self.controller.prepareCount == preparesBefore + 1)
        #expect(self.controller.playCount == 0)
        #expect(willStartCount == 1)
        #expect(!self.sut.isPageUnloaded)
    }

    @Test("A seek while the page is freed moves where play resumes")
    func seekWhileFreedMovesResume() {
        self.pauseVideoAt42()
        self.sut.unloadPausedPage()

        self.sut.seek(to: 70)
        #expect(self.sut.progress == 70)
        self.sut.playPause()

        #expect(self.controller.reloadResumeSeconds == [70])
    }

    @Test("Opening the freed video's page loads it silent, paused at the saved position")
    func openingThePageRestoresPaused() {
        self.pauseVideoAt42()
        self.sut.unloadPausedPage()
        var willStartCount = 0
        self.sut.playbackWillStart = { willStartCount += 1 }

        YouTubeWatchPlaybackLifecycle.presentSurface(
            video: self.video,
            player: self.sut,
            usesCookieFreeDataStore: false,
            data: .empty
        )

        #expect(self.controller.silentReloadedVideoIds == ["abc"])
        #expect(self.controller.silentReloadResumeSeconds == [42])
        #expect(self.controller.reloadedVideoIds.isEmpty)
        #expect(!self.sut.isPageUnloaded)
        #expect(!self.sut.isPlaying)
        #expect(!self.sut.isPlaybackLoading)
        #expect(willStartCount == 0)

        // YouTube starts the new page; the pause holds, and the seek bar
        // stays at 42 until the page gets there.
        let pausesBefore = self.controller.pauseCount
        self.sut.updatePlaybackState(.init(
            isPlaying: true,
            progress: 0.3,
            duration: 300,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))
        #expect(!self.sut.isPlaying)
        #expect(self.controller.pauseCount == pausesBefore + 1)
        #expect(self.sut.progress == 42)

        self.sut.updatePlaybackState(.init(
            isPlaying: false,
            progress: 42,
            duration: 300,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc",
            didApplyPendingSeek: true,
            pendingSeekTarget: 42,
            pendingSeekVideoId: "abc"
        ))
        #expect(self.sut.progress == 42)

        // Play now plays this page, audibly, without another load.
        let volumesBefore = self.controller.volumes.count
        self.sut.resume()
        #expect(self.controller.reloadedVideoIds.isEmpty)
        #expect(self.controller.playCount == 1)
        #expect(self.controller.volumes.count == volumesBefore + 1)
        #expect(self.controller.volumes.last == self.sut.volume)
        #expect(willStartCount == 1)
    }

    @Test("A play before the silent page reports loads the video again, audibly")
    func playBeforeSilentPageReportsReloads() {
        self.pauseVideoAt42()
        self.sut.unloadPausedPage()
        self.sut.restoreUnloadedPageForDisplay()

        self.sut.resume()

        #expect(self.controller.reloadedVideoIds == ["abc"])
        #expect(self.controller.reloadResumeSeconds == [42])
        #expect(self.controller.volumes.last == self.sut.volume)
    }

    @Test("Volume changes wait while the page is silent")
    func volumeWaitsWhileSilent() {
        self.pauseVideoAt42()
        self.sut.unloadPausedPage()
        self.sut.restoreUnloadedPageForDisplay()
        let volumesBefore = self.controller.volumes

        self.sut.volume = 0.4
        #expect(self.controller.volumes == volumesBefore)

        self.sut.updatePlaybackState(.init(
            isPlaying: false,
            progress: 42,
            duration: 300,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))
        self.sut.resume()
        #expect(self.controller.volumes.last == 0.4)
    }

    @Test("A playing video is never shown again silent")
    func restoreNeedsAPausedFreedVideo() {
        self.pauseVideoAt42()
        self.sut.restoreUnloadedPageForDisplay()
        #expect(self.controller.silentReloadedVideoIds.isEmpty)

        self.sut.unloadPausedPage()
        self.sut.restoreUnloadedPageForDisplay()
        self.sut.restoreUnloadedPageForDisplay()
        #expect(self.controller.silentReloadedVideoIds == ["abc"])
    }

    @Test("The player bar's slot shows the thumbnail of a freed video")
    func playerBarSlotShowsThumbnailWhileFreed() {
        #expect(YouTubePlayerBarSurfaceSlot.content(for: .playerBar, isPageUnloaded: true) == .thumbnail)
        #expect(YouTubePlayerBarSurfaceSlot.content(for: .playerBar, isPageUnloaded: false) == .video)
    }

    @Test("Stop forgets a freed page")
    func stopClearsFreedPage() {
        self.pauseVideoAt42()
        self.sut.unloadPausedPage()

        self.sut.stop()

        #expect(!self.sut.isPageUnloaded)
        #expect(self.sut.currentVideo == nil)
    }
}

// MARK: - MusicPageUnloadTests

@Suite("Freeing the paused music page", .serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct MusicPageUnloadTests {
    /// A track paused at 95 s, as starting a video leaves it.
    private func makePausedPlayer() -> PlayerService {
        let player = PlayerService()
        player.currentTrack = Song.placeholder(videoId: "song-1")
        player.pendingPlayVideoId = "song-1"
        player.progress = 95
        player.duration = 240
        player.state = .paused
        return player
    }

    @Test("A paused track's page can go unless something shows or routes it")
    func musicGuards() {
        let player = self.makePausedPlayer()
        #expect(player.canUnloadPausedPlaybackPage(hasPage: true))
        #expect(!player.canUnloadPausedPlaybackPage(hasPage: false))

        player.showVideo = true
        #expect(!player.canUnloadPausedPlaybackPage(hasPage: true))
        player.showVideo = false

        player.updateAirPlayStatus(isConnected: true)
        #expect(!player.canUnloadPausedPlaybackPage(hasPage: true))
        player.updateAirPlayStatus(isConnected: false)

        player.state = .playing
        #expect(!player.canUnloadPausedPlaybackPage(hasPage: true))
        player.state = .loading
        #expect(!player.canUnloadPausedPlaybackPage(hasPage: true))
    }

    @Test("Freeing the page turns the track into a deferred restore at its position")
    func unloadDefersRestore() {
        let player = self.makePausedPlayer()

        player.prepareForPlaybackPageUnload()

        #expect(player.isPendingRestoredLoadDeferred)
        #expect(player.shouldForcePendingRestoredLoad)
        #expect(player.pendingRestoredSeek == 95)
        #expect(player.pendingPlayVideoId == "song-1")
        #expect(player.state == .paused)
        #expect(player.holdsPlaybackPageUnloaded)
        #expect(!player.shouldAutoloadPendingVideo)
        #expect(!MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: true,
            pendingVideoId: player.pendingPlayVideoId,
            isPendingRestoredLoadDeferred: player.isPendingRestoredLoadDeferred,
            showVideo: false,
            holdsPlaybackPageUnloaded: player.holdsPlaybackPageUnloaded
        ))
    }

    @Test("A restore that is already deferred keeps its own target")
    func alreadyDeferredRestoreKeepsTarget() {
        let player = self.makePausedPlayer()
        player.pendingRestoredSeek = 12
        player.isPendingRestoredLoadDeferred = true

        player.prepareForPlaybackPageUnload()

        #expect(player.pendingRestoredSeek == 12)
        #expect(!player.shouldForcePendingRestoredLoad)
        #expect(player.holdsPlaybackPageUnloaded)
    }

    @Test("Play loads the freed track again at its saved position")
    func resumeReloadsAtSavedPosition() async {
        let player = self.makePausedPlayer()
        player.prepareForPlaybackPageUnload()

        await player.resume()

        #expect(!player.isPendingRestoredLoadDeferred)
        #expect(player.isRestoringPlaybackSession)
        #expect(player.pendingRestoredSeek == 95)
        #expect(!player.holdsPlaybackPageUnloaded)
        #expect(player.shouldAutoloadPendingVideo)
        // The persistent player mounts again, creates a page and loads the track.
        #expect(MainWindow.shouldMountPersistentPlayer(
            isLoggedIn: true,
            pendingVideoId: player.pendingPlayVideoId,
            isPendingRestoredLoadDeferred: player.isPendingRestoredLoadDeferred,
            showVideo: false,
            holdsPlaybackPageUnloaded: player.holdsPlaybackPageUnloaded
        ))
    }

    @Test("The music page frees its WebView, and a new one ends the hold")
    func musicPageTearsDownAndRecreates() {
        let player = self.makePausedPlayer()
        let host = SingletonPlayerWebView.makeTestInstance()
        let webKitManager = WebKitManager.makeTestInstance()
        _ = host.getWebView(webKitManager: webKitManager, playerService: player)
        defer { host.tearDown() }
        let page = MusicPlayerPage(playerService: player, host: host)
        #expect(page.canUnloadPausedPage)
        #expect(!page.isPlayingForPageUnload)

        page.unloadPausedPage()

        #expect(host.webView == nil)
        #expect(host.isHomePreloadSuppressedForDeferredRestore)
        #expect(player.holdsPlaybackPageUnloaded)
        #expect(!page.canUnloadPausedPage)

        // The music video window opens and needs a page: it exists again.
        _ = host.getWebView(webKitManager: webKitManager, playerService: player)
        #expect(!player.isPlaybackPageUnloaded)
        #expect(!player.holdsPlaybackPageUnloaded)
    }
}

// MARK: - FreedVideoLighterPlayerTests

/// A freed video (ADR-0074) on the Lighter Video Player (ADR-0075): it comes
/// back on the page the session picks, at its saved position.
@Suite("Freed video on the Lighter Video Player", .serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct FreedVideoLighterPlayerTests {
    private let videoId = "aqz-KE-bpKQ"
    private let refusedVideoId = "jNQXAC9IVRw"
    private let savedPosition = 492.7

    private func start(of url: URL) -> String? {
        URLComponents(url: url, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "start" }?.value
    }

    @Test("A freed video comes back as an embed, or on its watch page once refused, at its saved position")
    func freedVideoComesBackOnTheSessionsPage() throws {
        let watch = YouTubeWatchWebView.makeTestInstance()
        defer { watch.embedWatchdog?.cancel() }

        // The embed refused one video earlier this session.
        _ = try #require(watch.beginPlaybackPage(
            videoId: self.refusedVideoId,
            generation: 0,
            start: nil,
            lighterPlayerEnabled: true
        ))
        watch.currentVideoId = self.refusedVideoId
        watch.fallBackToWatchPage(fromEmbed: 0, refusal: .watchdog)
        #expect(watch.embedSession.refusedVideoIDs == [self.refusedVideoId])

        // Freeing a page keeps the session's refusals.
        watch.tearDown()
        watch.reloadVideoSilently(videoId: self.videoId, resumeAt: self.savedPosition)
        #expect(watch.pendingSeek == self.savedPosition)

        let embed = try #require(watch.beginPlaybackPage(
            videoId: self.videoId,
            generation: 1,
            start: self.savedPosition,
            lighterPlayerEnabled: true
        ))
        #expect(embed.isEmbed)
        #expect(self.start(of: embed.url) == "492")

        let watchPage = try #require(watch.beginPlaybackPage(
            videoId: self.refusedVideoId,
            generation: 2,
            start: self.savedPosition,
            lighterPlayerEnabled: true
        ))
        #expect(!watchPage.isEmbed)
        #expect(watchPage.url.path == "/watch")
    }

    @Test("An embed refused while a freed video reloads for display hands the watch page its silence and start")
    func embedFallbackDuringSilentReloadStaysSilent() throws {
        let watch = YouTubeWatchWebView.makeTestInstance()
        defer { watch.embedWatchdog?.cancel() }
        // What load() records for the freed page's paused, silent reload.
        watch.installsSilentDocuments = true
        _ = try #require(watch.beginPlaybackPage(
            videoId: self.videoId,
            generation: 0,
            start: self.savedPosition,
            lighterPlayerEnabled: true
        ))
        watch.pendingSeeksByGeneration[0] = self.savedPosition
        watch.currentVideoId = self.videoId

        watch.fallBackToWatchPage(fromEmbed: 0, refusal: .watchdog)

        #expect(watch.embedSession.refusedVideoIDs == [self.videoId])
        #expect(watch.silencesNextDocument)
        #expect(watch.pendingSeek == self.savedPosition)
    }

    @Test("An embed refused during ordinary playback falls back with sound")
    func embedFallbackDuringPlaybackKeepsSound() throws {
        let watch = YouTubeWatchWebView.makeTestInstance()
        defer { watch.embedWatchdog?.cancel() }
        _ = try #require(watch.beginPlaybackPage(
            videoId: self.videoId,
            generation: 0,
            start: nil,
            lighterPlayerEnabled: true
        ))
        watch.currentVideoId = self.videoId

        watch.fallBackToWatchPage(fromEmbed: 0, refusal: .watchdog)

        #expect(watch.embedSession.refusedVideoIDs == [self.videoId])
        #expect(!watch.silencesNextDocument)
    }
}
