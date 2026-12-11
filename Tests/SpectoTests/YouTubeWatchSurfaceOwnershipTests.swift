import AppKit
import Testing
@testable import Specto

// MARK: - YouTubeWatchSurfaceOwnershipTests

@MainActor
struct YouTubeWatchSurfaceOwnershipTests {
    @Test("A late outgoing Shorts host cannot reclaim the selected surface")
    func lateOutgoingShortsHostCannotReclaimSelectedSurface() {
        let surface = NSView()
        let firstContainer = NSView()
        let secondContainer = NSView()

        #expect(YouTubeWatchSurfaceAttachment.claim(
            surface: surface,
            in: firstContainer,
            expectedVideoId: "short-a",
            currentVideoId: "short-a"
        ))
        #expect(YouTubeWatchSurfaceAttachment.claim(
            surface: surface,
            in: secondContainer,
            expectedVideoId: "short-b",
            currentVideoId: "short-b"
        ))
        #expect(!YouTubeWatchSurfaceAttachment.claim(
            surface: surface,
            in: firstContainer,
            expectedVideoId: "short-a",
            currentVideoId: "short-b"
        ))
        #expect(!YouTubeWatchSurfaceAttachment.claim(
            surface: surface,
            in: firstContainer,
            expectedVideoId: "short-a",
            currentVideoId: nil
        ))

        #expect(surface.superview === secondContainer)
        #expect(!firstContainer.subviews.contains { $0 === surface })
    }

    @Test("Unscoped watch and floating hosts retain existing handoff behavior")
    func unscopedHostsCanClaimSurface() {
        let surface = NSView()
        let watchContainer = NSView()
        let floatingContainer = NSView()

        #expect(YouTubeWatchSurfaceAttachment.claim(
            surface: surface,
            in: watchContainer,
            expectedVideoId: nil,
            currentVideoId: nil
        ))
        #expect(YouTubeWatchSurfaceAttachment.claim(
            surface: surface,
            in: floatingContainer,
            expectedVideoId: nil,
            currentVideoId: "current-video"
        ))
        #expect(surface.superview === floatingContainer)
    }

    @Test("A host claims the surface only while its container is in a window")
    func hostClaimsOnlyInWindow() {
        let container = YouTubeWatchContainerView()
        var claims = 0
        container.claimSurface = { claims += 1 }

        // A covered navigation page: alive and updating, but out of the window.
        container.claimSurfaceIfOnScreen()
        #expect(claims == 0)

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView?.addSubview(container)
        #expect(claims == 1)

        container.claimSurfaceIfOnScreen()
        #expect(claims == 2)

        container.removeFromSuperview()
        container.claimSurfaceIfOnScreen()
        #expect(claims == 2)
    }

    @Test("A host waiting for its hidden window claims the surface once, when the window shows")
    func hostWaitingForHiddenWindowClaimsWhenShown() {
        let container = YouTubeWatchContainerView()
        var claims = 0
        container.claimSurface = { claims += 1 }
        let window = OcclusionTestWindow()
        window.contentView?.addSubview(container)
        #expect(claims == 1)

        // A freed page's host in a hidden window (ADR-0074).
        container.claimSurfaceWhenWindowShows()
        window.postOcclusionChange(isShown: false)
        #expect(claims == 1)

        window.postOcclusionChange(isShown: true)
        #expect(claims == 2)

        window.postOcclusionChange(isShown: false)
        window.postOcclusionChange(isShown: true)
        #expect(claims == 2)
    }

    @Test("A host that leaves its window stops waiting for it to show")
    func hostLeavingWindowStopsWaiting() {
        let container = YouTubeWatchContainerView()
        var claims = 0
        container.claimSurface = { claims += 1 }
        let window = OcclusionTestWindow()
        window.contentView?.addSubview(container)
        container.claimSurfaceWhenWindowShows()

        container.removeFromSuperview()
        window.postOcclusionChange(isShown: true)
        #expect(claims == 1)
    }
}

// MARK: - OcclusionTestWindow

/// A window that reports the occlusion state a test sets, without going on screen.
private final class OcclusionTestWindow: NSWindow {
    private var isShown = false

    override var occlusionState: NSWindow.OcclusionState {
        self.isShown ? .visible : []
    }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        self.isReleasedWhenClosed = false
    }

    func postOcclusionChange(isShown: Bool) {
        self.isShown = isShown
        NotificationCenter.default.post(name: NSWindow.didChangeOcclusionStateNotification, object: self)
    }
}
