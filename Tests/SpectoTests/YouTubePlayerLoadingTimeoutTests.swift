import Testing
@testable import Specto

@Suite("YouTube loading timeout", .serialized, .tags(.service))
@MainActor
struct YouTubePlayerLoadingTimeoutTests {
    @Test("Settled empty media becomes reloadable after the bounded fallback")
    func emptyMediaBecomesReloadableAfterTimeout() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        service.updatePlaybackState(.init(
            isPlaying: false,
            progress: 0,
            duration: 0,
            hasReadyMedia: false,
            hasMediaError: false,
            videoId: "abc"
        ))

        #expect(service.isPlaybackLoading)
        try await self.waitUntil { !service.isPlaybackLoading }
        #expect(!service.isPlaybackLoading)
        #expect(controller.cancelPendingLoadCount == 1)
        #expect(service.pendingPausedIdentityReloadVideoId == "abc")

        service.playPause()

        #expect(controller.reloadedVideoIds == ["abc"])
        #expect(controller.playCount == 0)
        #expect(controller.pauseCount == 0)
    }

    @Test("A pre-ready SPA drift restarts the bounded loading fallback")
    func preReadyDriftRestartsLoadingTimeout() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "a"))
        service.updatePlaybackState(.init(
            isPlaying: false,
            progress: 0,
            duration: 0,
            hasReadyMedia: false,
            hasMediaError: false,
            videoId: "b",
            boundVideoId: "a"
        ))

        #expect(service.currentVideo?.videoId == "b")
        #expect(service.isPlaybackLoading)
        try await self.waitUntil { !service.isPlaybackLoading }
        #expect(!service.isPlaybackLoading)
    }

    @Test("A timed-out active navigation is cancelled before it is deferred")
    func timedOutActiveNavigationIsCancelled() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        controller.cancelPendingLoadResult = true
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        controller.onCancelPendingLoad = { [weak service] in
            service?.handleWebNavigationCancellation()
        }
        service.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        service.updatePlaybackState(.init(
            isPlaying: false,
            progress: 0,
            duration: 0,
            hasReadyMedia: false,
            hasMediaError: false,
            videoId: "abc"
        ))

        try await self.waitUntil { !service.isPlaybackLoading }

        #expect(controller.cancelPendingLoadCount == 1)
        #expect(service.pendingPausedIdentityReloadVideoId == "abc")
        service.playPause()
        #expect(controller.reloadedVideoIds == ["abc"])
    }

    @Test("A late playing update cannot consume a timed-out deferred reload")
    func latePlayingUpdateCannotConsumeTimedOutReload() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        service.updatePlaybackState(.init(
            isPlaying: false,
            progress: 0,
            duration: 0,
            hasReadyMedia: false,
            hasMediaError: false,
            videoId: "abc"
        ))
        try await self.waitUntil { !service.isPlaybackLoading }

        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 0,
            duration: 100,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))

        #expect(service.pendingPausedIdentityReloadVideoId == "abc")
        #expect(controller.reloadedVideoIds.isEmpty)
        #expect(!service.isPlaying)
        #expect(controller.pauseCount == 1)

        service.playPause()
        #expect(controller.reloadedVideoIds == ["abc"])
    }

    @Test("An unready SPA drift starts loading after outgoing media was ready")
    func unreadyDriftStartsLoadingAfterReadyOutgoingMedia() {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .seconds(1)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "a"))
        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 15,
            duration: 100,
            hasReadyMedia: true,
            videoId: "a",
            boundVideoId: "a"
        ))
        #expect(!service.isPlaybackLoading)

        service.updatePlaybackState(.init(
            isPlaying: false,
            progress: 0,
            duration: 0,
            hasReadyMedia: false,
            videoId: "b",
            boundVideoId: "a"
        ))

        #expect(service.currentVideo?.videoId == "b")
        #expect(service.isPlaybackLoading)
    }

    @Test("Ready outgoing media does not clear the incoming video's loading cycle")
    func readyOutgoingMediaDoesNotClearIncomingLoading() {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "a"))
        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 15,
            duration: 100,
            hasReadyMedia: true,
            videoId: "b",
            boundVideoId: "a"
        ))

        #expect(service.currentVideo?.videoId == "b")
        #expect(service.isPlaybackLoading)
    }

    @Test("Ready incoming media completes loading after page drift")
    func readyIncomingMediaCompletesLoadingAfterDrift() {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(playbackController: controller)
        service.play(video: MockYouTubeClient.makeVideo(videoId: "a"))
        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 0,
            duration: 100,
            hasReadyMedia: true,
            videoId: "b",
            boundVideoId: "b"
        ))

        #expect(service.currentVideo?.videoId == "b")
        #expect(!service.isPlaybackLoading)
    }

    @Test("A stale ready advertisement does not clear a newer video's loading cycle")
    func staleReadyAdvertisementDoesNotClearIncomingLoading() {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "a"))
        service.play(video: MockYouTubeClient.makeVideo(videoId: "b"))
        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 0,
            duration: 15,
            hasReadyMedia: true,
            videoId: "creative",
            boundVideoId: "a",
            isAd: true
        ))

        #expect(service.currentVideo?.videoId == "b")
        #expect(service.isPlaybackLoading)
    }

    @Test("A timed-out identity reload remains retryable after pause and resume")
    func timedOutIdentityReloadRemainsRetryable() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 12,
            duration: 100,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))

        service.reloadCurrentVideoForIdentitySwitch()
        try await self.waitUntil { !service.isPlaybackLoading }
        #expect(!service.isPlaybackLoading)

        service.pause()
        service.resume()

        #expect(controller.reloadedVideoIds == ["abc", "abc"])
        #expect(controller.playCount == 0)
    }

    @Test("A same-video replacement load receives its own timeout window")
    func sameVideoReplacementReceivesIndependentTimeout() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .seconds(1)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        try await Task.sleep(for: .milliseconds(700))
        service.reloadCurrentVideoForIdentitySwitch()
        try await Task.sleep(for: .milliseconds(400))

        #expect(service.isPlaybackLoading)

        try await self.waitUntil(
            timeout: .seconds(2),
            condition: { !service.isPlaybackLoading }
        )
        #expect(!service.isPlaybackLoading)
    }

    @Test("An advertisement before the video keeps its load from timing out")
    func advertisementKeepsLoadAlive() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(300)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "content"))

        // The advertisement plays for three times the wait, bound to its own ID as YouTube's
        // player reports it, so it never counts as the video's own media.
        let clock = ContinuousClock()
        let advertisementEnds = clock.now.advanced(by: .milliseconds(900))
        var advertisementProgress = 0.0
        while clock.now < advertisementEnds {
            advertisementProgress += 0.01
            service.updatePlaybackState(.init(
                isPlaying: true,
                progress: advertisementProgress,
                duration: 30,
                hasReadyMedia: true,
                videoId: "creative",
                boundVideoId: "creative",
                isAd: true
            ))
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(service.isPlaybackLoading)
        #expect(controller.cancelPendingLoadCount == 0)
        #expect(service.pendingPausedIdentityReloadVideoId == nil)

        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 0,
            duration: 100,
            hasReadyMedia: true,
            videoId: "content",
            boundVideoId: "content"
        ))

        #expect(!service.isPlaybackLoading)
        #expect(service.isPlaying)
        #expect(controller.cancelPendingLoadCount == 0)
    }

    @Test("Once an advertisement goes quiet, the wait for the video is bounded again")
    func loadTimesOutAfterAdvertisementGoesQuiet() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "content"))
        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 1,
            duration: 30,
            hasReadyMedia: true,
            videoId: "creative",
            boundVideoId: "creative",
            isAd: true
        ))

        #expect(service.isPlaybackLoading)
        try await self.waitUntil { !service.isPlaybackLoading }
        #expect(!service.isPlaybackLoading)
        #expect(controller.cancelPendingLoadCount == 1)
        #expect(service.pendingPausedIdentityReloadVideoId == "content")
    }

    @Test(
        "An advertisement that is paused or stands still gets no more time",
        arguments: [false, true]
    )
    func idleAdvertisementStillTimesOut(isPlaying: Bool) async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(100)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "content"))

        // The page goes on reporting it, at the same place every time.
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        while service.isPlaybackLoading, clock.now < deadline {
            service.updatePlaybackState(.init(
                isPlaying: isPlaying,
                progress: 4,
                duration: 30,
                hasReadyMedia: true,
                videoId: "creative",
                boundVideoId: "creative",
                isAd: true
            ))
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!service.isPlaybackLoading)
        #expect(controller.cancelPendingLoadCount == 1)
        #expect(service.pendingPausedIdentityReloadVideoId == "content")
    }

    @Test("Media marked as an advertisement under the video's own ID gets no more time")
    func unboundMediaUnderTheVideosIDStillTimesOut() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(100)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "content"))

        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(10))
        var progress = 0.0
        while service.isPlaybackLoading, clock.now < deadline {
            progress += 0.01
            service.updatePlaybackState(.init(
                isPlaying: true,
                progress: progress,
                duration: 30,
                hasReadyMedia: true,
                videoId: "content",
                boundVideoId: "other",
                isAd: true
            ))
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(!service.isPlaybackLoading)
        #expect(controller.cancelPendingLoadCount == 1)
        #expect(service.pendingPausedIdentityReloadVideoId == "content")
    }

    @Test("A load that only now reached its player gets its whole wait again")
    func extendedLoadGetsItsWholeWaitAgain() async throws {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .seconds(2)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))

        // Wide of the deadline on both sides, for a machine that wakes a sleeper late.
        try await Task.sleep(for: .milliseconds(1200))
        service.extendPlaybackLoading()
        try await Task.sleep(for: .milliseconds(1200))

        // 2.4 s after it began, and 1.2 s after it was given its time again.
        #expect(service.isPlaybackLoading)
        #expect(controller.cancelPendingLoadCount == 0)

        try await self.waitUntil { !service.isPlaybackLoading }
        #expect(controller.cancelPendingLoadCount == 1)
    }

    @Test("Extending does not start a wait that is over")
    func extendingDoesNotRestartFinishedLoad() {
        let controller = MockYouTubeWatchPlaybackController()
        let service = YouTubePlayerService(
            playbackController: controller,
            playbackLoadingTimeout: .milliseconds(10)
        )
        service.play(video: MockYouTubeClient.makeVideo(videoId: "abc"))
        service.updatePlaybackState(.init(
            isPlaying: true,
            progress: 0,
            duration: 100,
            hasReadyMedia: true,
            videoId: "abc",
            boundVideoId: "abc"
        ))

        service.extendPlaybackLoading()

        #expect(!service.isPlaybackLoading)
    }

    private func waitUntil(
        timeout: Duration = .seconds(10),
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: timeout)
        while !condition(), clock.now < deadline {
            try await Task.sleep(for: .milliseconds(5))
        }
    }
}
