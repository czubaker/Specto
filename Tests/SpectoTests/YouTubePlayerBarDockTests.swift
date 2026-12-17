import AppKit
import SwiftUI
import Testing
@testable import Specto

// MARK: - YouTubePlayerBarDockTests

/// A playing video the user leaves shrinks into the player bar's slot and
/// moves on from there without a reload (ADR-0073).
@Suite("YouTube player bar dock", .serialized, .tags(.service), .timeLimit(.minutes(1)))
@MainActor
struct YouTubePlayerBarDockTests {
    private let controller = MockYouTubeWatchPlaybackController()

    private func makePlayer(_ behavior: YouTubeLeaveVideoBehavior = .shrinkIntoPlayerBar) -> YouTubePlayerService {
        YouTubePlayerService(playbackController: self.controller, leaveVideoBehavior: { behavior })
    }

    /// Plays `videoId` on its watch page and reports it playing.
    private func playOnWatchPage(_ player: YouTubePlayerService, videoId: String = "abc") {
        player.play(video: MockYouTubeClient.makeVideo(videoId: videoId))
        player.activeInlineVideoId = videoId
        player.updatePlaybackState(.init(
            isPlaying: true, progress: 12, duration: 120,
            videoId: videoId, title: nil, isAd: false
        ))
    }

    @Test("Leaving a playing video shrinks it into the bar without reloading it")
    func leavingShrinksIntoTheBar() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)

        player.inlineSurfaceWillDisappear(videoId: "abc")

        #expect(player.surfaceLocation == .playerBar)
        #expect(player.currentVideo?.videoId == "abc")
        #expect(player.activeInlineVideoId == nil)
        #expect(self.controller.loadedVideoIds == ["abc"])
        #expect(self.controller.reloadedVideoIds.isEmpty)
        #expect(self.controller.tearDownCount == 0)
        #expect(self.controller.pauseCount == 0)
    }

    @Test("A paused video stops when left, whatever the choice")
    func pausedVideoStops() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.updatePlaybackState(.init(
            isPlaying: false, progress: 12, duration: 120,
            videoId: "abc", title: nil, isAd: false
        ))

        player.inlineSurfaceWillDisappear(videoId: "abc")

        #expect(player.surfaceLocation == .none)
        #expect(player.currentVideo == nil)
        #expect(self.controller.tearDownCount == 1)
    }

    @Test("Each choice hands a playing video off its own way")
    func eachChoiceHandsOff() {
        let expected: [(YouTubeLeaveVideoBehavior, YouTubePlayerService.SurfaceLocation)] = [
            (.shrinkIntoPlayerBar, .playerBar),
            (.popOutToWindow, .floating),
            (.stop, .none),
        ]
        for (behavior, location) in expected {
            let player = self.makePlayer(behavior)
            self.playOnWatchPage(player)
            player.inlineSurfaceWillDisappear(videoId: "abc")
            #expect(player.surfaceLocation == location, "\(behavior)")
        }
    }

    @Test("Going back to the video docks it inline on its watch page, still without a reload")
    func returningDocksInline() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.inlineSurfaceWillDisappear(videoId: "abc")

        player.returnToWatchPage()
        #expect(player.popInRequest?.videoId == "abc")

        // The content view opens the watch page, which adopts the video.
        player.consumePopInRequest()
        YouTubeWatchPlaybackLifecycle.presentSurface(
            video: MockYouTubeClient.makeVideo(videoId: "abc"),
            player: player,
            usesCookieFreeDataStore: false,
            data: .empty
        )

        #expect(player.surfaceLocation == .inline)
        #expect(player.activeInlineVideoId == "abc")
        #expect(self.controller.loadedVideoIds == ["abc"])
        #expect(self.controller.reloadedVideoIds.isEmpty)
    }

    @Test("Going back to the video works only from the bar or the pop-out window")
    func returnNeedsSomewhereToReturnFrom() {
        let player = self.makePlayer()
        player.returnToWatchPage()
        #expect(player.popInRequest == nil)

        self.playOnWatchPage(player)
        player.returnToWatchPage()
        #expect(player.popInRequest == nil)

        player.popOutToWindow()
        player.returnToWatchPage()
        #expect(player.popInRequest?.videoId == "abc")
    }

    @Test("The floating window's pop-in still asks only from the window")
    func popInStaysWindowOnly() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.dockInPlayerBar()

        player.requestPopIn()
        #expect(player.popInRequest == nil)
    }

    @Test("Pop Out moves the video from the bar to the floating window")
    func popOutFromTheBar() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.inlineSurfaceWillDisappear(videoId: "abc")

        player.popOutToWindow()

        #expect(player.surfaceLocation == .floating)
        #expect(player.currentVideo?.videoId == "abc")
        #expect(self.controller.tearDownCount == 0)
        #expect(!player.showsMainWindowPlayerBar)
    }

    @Test("Close Video stops it")
    func closeFromTheBar() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.inlineSurfaceWillDisappear(videoId: "abc")

        player.stop()

        #expect(player.surfaceLocation == .none)
        #expect(player.currentVideo == nil)
        #expect(self.controller.tearDownCount == 1)
    }

    @Test("Switching to YouTube Music pauses the video in the bar and keeps it there")
    func sourceSwitchPausesInTheBar() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.inlineSurfaceWillDisappear(videoId: "abc")

        player.prepareForSourceSwitch()

        #expect(self.controller.pauseCount == 1)
        #expect(player.surfaceLocation == .playerBar)
        #expect(player.currentVideo?.videoId == "abc")
        #expect(self.controller.tearDownCount == 0)
    }

    @Test("Skipping while in the bar keeps the video there")
    func skipKeepsTheBar() async {
        let player = self.makePlayer()
        self.playOnWatchPage(player, videoId: "first")
        player.inlineSurfaceWillDisappear(videoId: "first")
        player.setUpNext([MockYouTubeClient.makeVideo(videoId: "second")])

        await player.skipForward()

        #expect(player.currentVideo?.videoId == "second")
        #expect(player.surfaceLocation == .playerBar)
        #expect(player.skipNavigationRequest == nil)
    }

    @Test("A refresh leaves the video in the bar")
    func refreshKeepsTheBar() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.inlineSurfaceWillDisappear(videoId: "abc")

        player.reloadCurrentVideo()

        #expect(player.surfaceLocation == .playerBar)
    }

    @Test("Opening another video takes it to that video's watch page")
    func playingAnotherVideoDocksInline() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.inlineSurfaceWillDisappear(videoId: "abc")

        player.play(video: MockYouTubeClient.makeVideo(videoId: "other"))

        #expect(player.surfaceLocation == .inline)
        #expect(player.currentVideo?.videoId == "other")
    }

    @Test("The bar shows while a video is in it")
    func barShowsWhileDocked() {
        let player = self.makePlayer()
        self.playOnWatchPage(player)
        player.inlineSurfaceWillDisappear(videoId: "abc")

        #expect(player.showsMainWindowPlayerBar)
    }
}

// MARK: - YouTubePlayerBarSurfaceSlotPolicyTests

@Suite("YouTube player bar video slot")
@MainActor
struct YouTubePlayerBarSurfaceSlotPolicyTests {
    @Test("The video's mask mirrors with the slot in a right-to-left layout")
    func maskMirrorsRightToLeft() {
        let bounds = CGRect(
            x: 0, y: 0, width: YouTubePlayerBarMetrics.surfaceSlotWidth, height: YouTubePlayerBarMetrics.surfaceSlotHeight
        )
        // Just inside the corners: the 20pt leading corner cuts its point
        // away, the 8pt trailing corner keeps its.
        let left = CGPoint(x: 4, y: 4)
        let right = CGPoint(x: bounds.maxX - 4, y: 4)

        let leftToRight = YouTubePlayerBarSurfaceSlot.maskPath(in: bounds, layoutDirection: .leftToRight)
        #expect(!leftToRight.contains(left))
        #expect(leftToRight.contains(right))

        let rightToLeft = YouTubePlayerBarSurfaceSlot.maskPath(in: bounds, layoutDirection: .rightToLeft)
        #expect(rightToLeft.contains(left))
        #expect(!rightToLeft.contains(right))
        #expect(rightToLeft.boundingBox == leftToRight.boundingBox)
    }

    @Test("The slot shows in the main window for a current video with Shrink chosen")
    func slotShowsWithShrink() {
        #expect(YouTubePlayerBarSurfaceSlot.isShown(
            isDetachedWindow: false, hasCurrentVideo: true, surfaceLocation: .inline, leaveBehavior: .shrinkIntoPlayerBar
        ))
        // Not without a video, and not in the pop-out window's own bar.
        #expect(!YouTubePlayerBarSurfaceSlot.isShown(
            isDetachedWindow: false, hasCurrentVideo: false, surfaceLocation: .none, leaveBehavior: .shrinkIntoPlayerBar
        ))
        #expect(!YouTubePlayerBarSurfaceSlot.isShown(
            isDetachedWindow: true, hasCurrentVideo: true, surfaceLocation: .floating, leaveBehavior: .shrinkIntoPlayerBar
        ))
    }

    @Test("The other choices leave the bar as it was, unless a video is already in it")
    func otherChoicesKeepTheBar() {
        for behavior in [YouTubeLeaveVideoBehavior.popOutToWindow, .stop] {
            #expect(!YouTubePlayerBarSurfaceSlot.isShown(
                isDetachedWindow: false, hasCurrentVideo: true, surfaceLocation: .inline, leaveBehavior: behavior
            ))
            // Changing the choice with a video in the bar doesn't orphan it.
            #expect(YouTubePlayerBarSurfaceSlot.isShown(
                isDetachedWindow: false, hasCurrentVideo: true, surfaceLocation: .playerBar, leaveBehavior: behavior
            ))
        }
    }

    @Test("The slot shows while the video plays in the system's Picture in Picture, whatever leaving does")
    func slotShowsInSystemPictureInPicture() {
        for behavior in [YouTubeLeaveVideoBehavior.popOutToWindow, .stop] {
            #expect(YouTubePlayerBarSurfaceSlot.isShown(
                isDetachedWindow: false, hasCurrentVideo: true, surfaceLocation: .inline, leaveBehavior: behavior,
                isInSystemPictureInPicture: true
            ))
        }
        #expect(!YouTubePlayerBarSurfaceSlot.isShown(
            isDetachedWindow: false, hasCurrentVideo: false, surfaceLocation: .none, leaveBehavior: .stop,
            isInSystemPictureInPicture: true
        ))
    }

    @Test("A video coming back from Picture in Picture goes to the bar only once its page is gone")
    func pictureInPictureReturnsToItsPage() {
        // Its page is still open: it comes back there.
        #expect(!YouTubePlayerService.returnsToPlayerBarAfterPictureInPicture(
            surfaceLocation: .inline, activeInlineVideoId: "abc", currentVideoId: "abc"
        ))
        // The page has gone: the player bar.
        #expect(YouTubePlayerService.returnsToPlayerBarAfterPictureInPicture(
            surfaceLocation: .inline, activeInlineVideoId: nil, currentVideoId: "abc"
        ))
        #expect(YouTubePlayerService.returnsToPlayerBarAfterPictureInPicture(
            surfaceLocation: .inline, activeInlineVideoId: "other", currentVideoId: "abc"
        ))
        // Already in the bar, or nothing playing: nothing moves.
        #expect(!YouTubePlayerService.returnsToPlayerBarAfterPictureInPicture(
            surfaceLocation: .playerBar, activeInlineVideoId: nil, currentVideoId: "abc"
        ))
        #expect(!YouTubePlayerService.returnsToPlayerBarAfterPictureInPicture(
            surfaceLocation: .inline, activeInlineVideoId: nil, currentVideoId: nil
        ))
    }

    @Test("The slot shows the video while it's in the bar, the thumbnail otherwise")
    func slotContent() {
        #expect(YouTubePlayerBarSurfaceSlot.content(for: .playerBar) == .video)
        for location in [YouTubePlayerService.SurfaceLocation.none, .inline, .floating] {
            #expect(YouTubePlayerBarSurfaceSlot.content(for: location) == .thumbnail)
        }
    }

    @Test("A click goes back to the video only from the bar or the pop-out window")
    func clickReturns() {
        #expect(YouTubePlayerBarSurfaceSlot.canReturnToWatchPage(from: .playerBar))
        #expect(YouTubePlayerBarSurfaceSlot.canReturnToWatchPage(from: .floating))
        #expect(!YouTubePlayerBarSurfaceSlot.canReturnToWatchPage(from: .inline))
        #expect(!YouTubePlayerBarSurfaceSlot.canReturnToWatchPage(from: .none))
    }

    @Test("The slot is 16:9 and sits inside the capsule, concentric with its end")
    func slotGeometry() {
        let width = YouTubePlayerBarMetrics.surfaceSlotWidth
        let height = YouTubePlayerBarMetrics.surfaceSlotHeight
        #expect(abs(width / height - 16 / 9) < 0.02)
        #expect(height + 2 * YouTubePlayerBarMetrics.surfaceSlotInset == YouTubePlayerBarMetrics.barHeight)
        #expect(YouTubePlayerBarMetrics.surfaceSlotLeadingRadius + YouTubePlayerBarMetrics.surfaceSlotInset
            == YouTubePlayerBarMetrics.barHeight / 2)
    }

    @Test("The leading side makes room for the slot before its items")
    func sideWidthWithSlot() {
        let items: [YouTubePlayerBarItem] = [.like, .dislike]
        let withoutSlot = YouTubePlayerBarMetrics.sideWidth(items, area: .leading, compact: true)
        let withSlot = YouTubePlayerBarMetrics.sideWidth(items, area: .leading, compact: true, hasSurfaceSlot: true)
        let slot = YouTubePlayerBarMetrics.surfaceSlotInset + YouTubePlayerBarMetrics.surfaceSlotWidth
        #expect(withSlot == slot + PlayerBarItemSpacing.nextToBlock + 28 + PlayerBarItemSpacing.betweenButtons + 28)
        #expect(withSlot > withoutSlot)
        // Alone, it's just the slot and its inset.
        #expect(YouTubePlayerBarMetrics.sideWidth([], area: .leading, compact: true, hasSurfaceSlot: true) == slot)
        // The trailing side never has it.
        #expect(YouTubePlayerBarMetrics.sideWidth(items, area: .trailing, compact: true, hasSurfaceSlot: true)
            == YouTubePlayerBarMetrics.sideWidth(items, area: .trailing, compact: true))
    }

    @Test("The standard bar with the slot keeps its details in the smallest main window")
    func standardBarFitsTheSmallestWindow() {
        let layout = YouTubePlayerBarItem.standardLayout
        // The slot takes over the thumbnail's place.
        let leading = (layout[.leading] ?? []).filter { $0 != .thumbnail && $0 != .videoInfo }
        // Float on Top shows only in the pop-out window's bar.
        let trailing = (layout[.trailing] ?? []).filter { $0 != .floatOnTop }
        let breakpoint = YouTubePlayerBarMetrics.hiddenDetailsBreakpoint(
            leading: leading,
            trailing: trailing,
            center: layout[.center] ?? [],
            hasSurfaceSlot: true
        )
        // The bar's 16pt margins on either side of the window.
        let smallestBar = MainWindowLayout.minimumWidth - 32
        #expect(breakpoint < smallestBar)
    }
}

// MARK: - YouTubePlayerBarSurfaceSlotsTests

@Suite("YouTube player bar slots in a window")
@MainActor
struct YouTubePlayerBarSurfaceSlotsTests {
    @Test("The newest slot to reach a window holds the video")
    func newestSlotHoldsTheVideo() {
        let slots = YouTubePlayerBarSurfaceSlots()
        let home = NSView()
        let channel = NSView()

        slots.slotDidEnterWindow(home)
        #expect(slots.isFrontmost(home))

        // A page pushed on top brings its own bar.
        slots.slotDidEnterWindow(channel)
        #expect(slots.isFrontmost(channel))
        #expect(!slots.isFrontmost(home))
    }

    @Test("When the newest slot leaves, the one still on screen takes over")
    func leavingHandsBack() {
        let slots = YouTubePlayerBarSurfaceSlots()
        let home = NSView()
        let channel = NSView()
        slots.slotDidEnterWindow(home)
        slots.slotDidEnterWindow(channel)

        #expect(slots.slotDidLeaveWindow(channel) === home)
        #expect(slots.isFrontmost(home))
        #expect(slots.slotDidLeaveWindow(home) == nil)
        #expect(slots.frontmost == nil)
    }

    @Test("A slot that comes back to the window is the newest again")
    func reenteringMovesToFront() {
        let slots = YouTubePlayerBarSurfaceSlots()
        let home = NSView()
        let channel = NSView()
        slots.slotDidEnterWindow(home)
        slots.slotDidEnterWindow(channel)

        // Going back: the root page's bar returns to the window before the
        // pushed page's bar leaves it.
        slots.slotDidEnterWindow(home)
        #expect(slots.isFrontmost(home))
        #expect(slots.slotDidLeaveWindow(channel) === home)
    }

    @Test("A slot that goes away without leaving its window is forgotten")
    func releasedSlotsAreForgotten() {
        let slots = YouTubePlayerBarSurfaceSlots()
        let home = NSView()
        slots.slotDidEnterWindow(home)
        autoreleasepool {
            let transient = NSView()
            slots.slotDidEnterWindow(transient)
            #expect(slots.isFrontmost(transient))
        }
        #expect(slots.isFrontmost(home))
    }
}

// MARK: - YouTubeWatchRedrawCoverTests

@Suite("YouTube video redraw cover", .serialized, .timeLimit(.minutes(1)))
@MainActor
struct YouTubeWatchRedrawCoverTests {
    /// A container holding a stand-in for the web view.
    private func makeContainer() -> (YouTubeWatchContainerView, NSView) {
        let container = YouTubeWatchContainerView(frame: CGRect(x: 0, y: 0, width: 1051, height: 591))
        let surface = NSView(frame: container.bounds)
        container.addSubview(surface)
        return (container, surface)
    }

    @Test("Moving between the slot and the watch page needs the cover; small changes don't")
    func coverNeedsALargeSizeChange() {
        let slot = CGSize(width: 74, height: 43)
        let page = CGSize(width: 1051, height: 591)
        #expect(YouTubeWatchContainerView.needsRedrawCover(from: slot, to: page))
        #expect(YouTubeWatchContainerView.needsRedrawCover(from: page, to: slot))
        // A page's layout settling, or one watch page handing it to the next.
        #expect(!YouTubeWatchContainerView.needsRedrawCover(from: CGSize(width: 1068, height: 601), to: page))
        #expect(!YouTubeWatchContainerView.needsRedrawCover(from: page, to: page))
        // A web view that never drew, or a container not laid out yet.
        #expect(!YouTubeWatchContainerView.needsRedrawCover(from: .zero, to: page))
        #expect(!YouTubeWatchContainerView.needsRedrawCover(from: slot, to: .zero))
    }

    @Test("The cover sits over the video until the page redraws")
    func coverComesOffOnRedraw() throws {
        let (container, surface) = self.makeContainer()
        var redrawn: (@MainActor () -> Void)?
        container.coverUntilRedrawn(surface) { redrawn = $0 }

        #expect(container.isCoveringRedraw)
        let cover = try #require(container.subviews.last)
        #expect(cover !== surface)
        #expect(cover.frame == container.bounds)

        let reportRedrawn = try #require(redrawn)
        reportRedrawn()
        #expect(!container.isCoveringRedraw)
        #expect(container.subviews.count == 1)
        #expect(container.subviews.first === surface)
    }

    @Test("The cover goes when the video leaves before it redraws")
    func coverLeavesWithTheVideo() {
        let (container, surface) = self.makeContainer()
        container.coverUntilRedrawn(surface) { _ in }
        #expect(container.isCoveringRedraw)

        surface.removeFromSuperview()
        #expect(!container.isCoveringRedraw)
        #expect(container.subviews.isEmpty)
    }

    @Test("An earlier move's redraw doesn't take a later move's cover off")
    func staleRedrawKeepsTheCover() {
        let (container, surface) = self.makeContainer()
        var callbacks: [@MainActor () -> Void] = []
        container.coverUntilRedrawn(surface) { callbacks.append($0) }
        container.coverUntilRedrawn(surface) { callbacks.append($0) }
        #expect(callbacks.count == 2)
        // One cover, not two.
        #expect(container.subviews.count == 2)

        callbacks[0]()
        #expect(container.isCoveringRedraw)
        callbacks[1]()
        #expect(!container.isCoveringRedraw)
    }

    @Test("The cover comes off on its own when the page never says it redrew")
    func coverTimesOut() async throws {
        let (container, surface) = self.makeContainer()
        container.coverUntilRedrawn(surface) { _ in }
        #expect(container.isCoveringRedraw)

        try await Task.sleep(for: YouTubeWatchContainerView.redrawCoverTimeout + .milliseconds(400))
        #expect(!container.isCoveringRedraw)
    }
}
