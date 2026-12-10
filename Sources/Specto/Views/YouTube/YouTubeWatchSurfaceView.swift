import SwiftUI
import WebKit

// MARK: - YouTubeWatchSurfaceView

/// Hosts the extracted YouTube video surface (the watch WebView) inside a
/// native view. Used by the inline WatchView, the floating window, and the
/// player bar's slot (ADR-0073); whichever is on screen reparents the
/// singleton WebView into itself.
struct YouTubeWatchSurfaceView: NSViewRepresentable {
    @Environment(YouTubePlayerService.self) private var youtubePlayer

    /// When present, this host may claim the singleton WebView only while that
    /// video is still selected. Shorts pages overlap briefly during paging, so
    /// an outgoing page can otherwise update late and steal the WebView back
    /// from the newly active page.
    let expectedVideoId: String?

    /// Where this host shows the video. It claims the WebView only while the
    /// player's surface is there: the floating window closes a moment after
    /// playback docks inline, and its host would otherwise take the WebView
    /// back into the closing window, leaving the watch page black.
    let location: YouTubePlayerService.SurfaceLocation

    init(expectedVideoId: String? = nil, location: YouTubePlayerService.SurfaceLocation = .inline) {
        self.expectedVideoId = expectedVideoId
        self.location = location
    }

    func makeNSView(context: Context) -> YouTubeWatchContainerView {
        let container = YouTubeWatchContainerView()
        if self.location == .playerBar {
            container.isPlayerBarSlot = true
            // Clipped here as well as by SwiftUI: the web view's layer is
            // AppKit's, and the slot's corners aren't all the same.
            container.maskLayoutDirection = context.environment.layoutDirection
            container.maskPath = { bounds, layoutDirection in
                YouTubePlayerBarSurfaceSlot.maskPath(in: bounds, layoutDirection: layoutDirection)
            }
        }
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.black.cgColor
        return container
    }

    func updateNSView(_ nsView: YouTubeWatchContainerView, context: Context) {
        nsView.maskLayoutDirection = context.environment.layoutDirection
        let player = self.youtubePlayer
        let location = self.location
        let expectedVideoId = self.expectedVideoId
        nsView.claimSurface = { [weak nsView] in
            guard let nsView, player.surfaceLocation == location,
                  !nsView.isPlayerBarSlot || YouTubePlayerBarSurfaceSlots.shared.isFrontmost(nsView)
            else { return }
            YouTubeWatchWebView.shared.ensureInHierarchy(
                container: nsView,
                expectedVideoId: expectedVideoId,
                selectedVideoId: player.currentVideo?.videoId
            )
        }
        // Read both here, even while the claim waits for the window, so
        // SwiftUI runs this update again when either changes: a Shorts page
        // can reach the window before its video is the selected one.
        let selectedVideoId = player.currentVideo?.videoId
        guard player.surfaceLocation == location, expectedVideoId == nil || expectedVideoId == selectedVideoId else {
            return
        }
        nsView.claimSurfaceIfOnScreen()
    }
}

// MARK: - YouTubeWatchSurfaceAttachment

@MainActor
enum YouTubeWatchSurfaceAttachment {
    @discardableResult
    static func claim(
        surface: NSView,
        in container: NSView,
        expectedVideoId: String?,
        currentVideoId: String?
    ) -> Bool {
        if let expectedVideoId, expectedVideoId != currentVideoId {
            return false
        }
        guard surface.superview !== container else { return true }
        surface.removeFromSuperview()
        container.addSubview(surface)
        return true
    }
}

// MARK: - YouTubeWatchContainerView

/// Custom NSView that keeps the WebView sized with the container.
final class YouTubeWatchContainerView: NSView {
    /// Moves the shared watch surface into this container. Runs only while
    /// the container is in a window: a navigation stack keeps covered pages
    /// alive, and updating, outside the window, and a covered watch page for
    /// the same video (left under the page that docking back from the pop-out
    /// pushes) would otherwise take the surface from the page on screen,
    /// leaving it black while the video plays. A page claims it again when it
    /// comes back into the window.
    var claimSurface: (() -> Void)?

    /// Whether this is a player bar's slot (ADR-0073). Every YouTube page has
    /// its own bar, so while one page replaces another both bars can be in
    /// the window: the slot joins ``YouTubePlayerBarSurfaceSlots`` while it's
    /// in a window, and claims the surface only as the newest one there.
    var isPlayerBarSlot = false

    /// The shape this container clips the video to, when it isn't a plain
    /// rectangle: the player bar's slot.
    var maskPath: ((CGRect, LayoutDirection) -> CGPath)?

    /// The layout direction ``maskPath`` follows, from SwiftUI's environment.
    var maskLayoutDirection: LayoutDirection = .leftToRight {
        didSet {
            if self.maskLayoutDirection != oldValue {
                self.needsLayout = true
            }
        }
    }

    func claimSurfaceIfOnScreen() {
        guard self.window != nil else { return }
        self.claimSurface?()
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.postsFrameChangedNotifications = true
        self.wantsLayer = true
        self.layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.isPlayerBarSlot {
            let slots = YouTubePlayerBarSurfaceSlots.shared
            if self.window != nil {
                slots.slotDidEnterWindow(self)
            } else if let next = slots.slotDidLeaveWindow(self) as? YouTubeWatchContainerView {
                // The bar left with the page under it: the bar still on
                // screen takes the video.
                next.claimSurfaceIfOnScreen()
            }
        }
        self.claimSurfaceIfOnScreen()
    }

    override func layout() {
        super.layout()
        // Overscan the WebView slightly: fractional-point rounding between
        // SwiftUI's aspect-fitted frame and the page's 100vw video leaves
        // hairline black slivers at the edges otherwise. The container's
        // layer clips the overflow.
        for subview in self.subviews where subview is WKWebView {
            subview.frame = self.bounds.insetBy(dx: -1.5, dy: -1.5)
        }
        if let maskPath, let layer = self.layer {
            // A layer of our own animates its changes unless told not to.
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let mask = layer.mask as? CAShapeLayer ?? CAShapeLayer()
            mask.frame = self.bounds
            mask.path = maskPath(self.bounds, self.maskLayoutDirection)
            layer.mask = mask
            CATransaction.commit()
        }
    }
}

// MARK: - YouTubePlayerBarSurfaceSlots

/// The player bar slots in a window that can hold the video shrunk into the
/// bar (ADR-0073), oldest first. Each YouTube page carries its own bar, and
/// during a navigation transition two pages' bars share the window: the
/// newest slot, on the page coming on screen, is the one that holds the
/// video. When it leaves, the newest one left takes over.
@MainActor
final class YouTubePlayerBarSurfaceSlots {
    static let shared = YouTubePlayerBarSurfaceSlots()

    private struct Slot {
        weak var view: NSView?
    }

    private var slots: [Slot] = []

    /// The newest slot still in a window, which holds the video.
    var frontmost: NSView? {
        self.slots.removeAll { $0.view == nil }
        return self.slots.last?.view
    }

    func isFrontmost(_ view: NSView) -> Bool {
        self.frontmost === view
    }

    /// A slot reached a window: it's the newest now.
    func slotDidEnterWindow(_ view: NSView) {
        self.slots.removeAll { $0.view == nil || $0.view === view }
        self.slots.append(Slot(view: view))
    }

    /// A slot left its window. Returns the slot that holds the video now.
    @discardableResult
    func slotDidLeaveWindow(_ view: NSView) -> NSView? {
        self.slots.removeAll { $0.view == nil || $0.view === view }
        return self.frontmost
    }
}
