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
            if player.isPageUnloaded {
                // The paused video's page was freed (ADR-0074): coming on
                // screen shows it again. Not during SwiftUI's update.
                guard expectedVideoId == nil || expectedVideoId == player.currentVideo?.videoId else { return }
                if nsView.window?.isVisible == true {
                    Task { @MainActor in
                        player.restoreUnloadedPageForDisplay()
                    }
                } else {
                    nsView.claimSurfaceWhenWindowShows()
                }
                return
            }
            YouTubeWatchWebView.shared.ensureInHierarchy(
                container: nsView,
                expectedVideoId: expectedVideoId,
                selectedVideoId: player.currentVideo?.videoId
            )
        }
        // Read these here, even while the claim waits for the window, so
        // SwiftUI runs this update again when any changes: a Shorts page
        // can reach the window before its video is the selected one, and a
        // freed page (ADR-0074) comes back as a new web view to claim.
        let selectedVideoId = player.currentVideo?.videoId
        _ = player.isPageUnloaded
        guard player.surfaceLocation == location, expectedVideoId == nil || expectedVideoId == selectedVideoId else {
            return
        }
        nsView.claimSurfaceIfOnScreen()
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

    /// Waits for this container's hidden or minimized window to show, then
    /// claims the surface once. A page freed while its window was hidden
    /// (ADR-0074) comes back this way: showing a window changes nothing
    /// SwiftUI watches, so no update would run the claim.
    private var windowShownObserver: (any NSObjectProtocol)?

    func claimSurfaceWhenWindowShows() {
        guard self.windowShownObserver == nil, let window = self.window else { return }
        // A nil queue runs the block as AppKit posts the change, on the main thread.
        self.windowShownObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didChangeOcclusionStateNotification,
            object: window,
            queue: nil
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.window?.occlusionState.contains(.visible) == true else { return }
                self.stopWaitingForWindow()
                self.claimSurfaceIfOnScreen()
            }
        }
    }

    private func stopWaitingForWindow() {
        if let windowShownObserver {
            NotificationCenter.default.removeObserver(windowShownObserver)
        }
        self.windowShownObserver = nil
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
        // A new window, or none: the claim below waits for it again if needed.
        self.stopWaitingForWindow()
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

    // MARK: Page and Bar Move

    /// Where the video was, in the window, as it leaves this container.
    struct Departure {
        let frameInWindow: CGRect
        let window: NSWindow
        let isPlayerBarSlot: Bool
    }

    /// This container on screen, for the container the video moves to next.
    var departure: Departure? {
        guard let window = self.window, self.bounds.width > 1, self.bounds.height > 1 else { return nil }
        return Departure(
            frameInWindow: self.convert(self.bounds, to: nil),
            window: window,
            isPlayerBarSlot: self.isPlayerBarSlot
        )
    }

    /// Whether the video moves across from one container to the other: between the watch page
    /// and the bar's slot, either way. One page's bar to the next page's, or one watch page to
    /// another, shows it in place, as before.
    static func movesBetween(fromPlayerBarSlot: Bool, toPlayerBarSlot: Bool) -> Bool {
        fromPlayerBarSlot != toPlayerBarSlot
    }

    // MARK: Redraw Cover

    /// Covers the video when it moves in from a container of a very different
    /// size, such as the player bar's slot and the watch page (ADR-0073).
    /// WebKit keeps showing its last frame, drawn at the old size in the
    /// top-left corner, until the page draws again at the new one.
    private var redrawCover: NSView?
    /// The surface under the cover, which takes it along when it leaves.
    private weak var coveredSurface: NSView?
    private var redrawCoverGeneration = 0

    /// How long the cover stays at most, when the page doesn't say it
    /// redrew: WebKit draws no frames for a window that's hidden or covered.
    static let redrawCoverTimeout: Duration = .milliseconds(500)

    /// Whether the cover is on.
    var isCoveringRedraw: Bool {
        self.redrawCover != nil
    }

    /// Whether moving the video from `oldSize` to `newSize` leaves WebKit's
    /// last frame visibly wrong until the page redraws: half or twice the
    /// size, or more. Small changes (a page's layout settling) redraw unseen.
    static func needsRedrawCover(from oldSize: CGSize, to newSize: CGSize) -> Bool {
        guard oldSize.width > 0, oldSize.height > 0, newSize.width > 0, newSize.height > 0 else { return false }
        let widthRatio = max(newSize.width / oldSize.width, oldSize.width / newSize.width)
        let heightRatio = max(newSize.height / oldSize.height, oldSize.height / newSize.height)
        return max(widthRatio, heightRatio) >= 2
    }

    /// Covers `surface` until `waitForRedraw` reports the page drew at the
    /// new size, or ``redrawCoverTimeout`` passes, whichever comes first.
    func coverUntilRedrawn(
        _ surface: NSView,
        waitForRedraw: (_ redrawn: @escaping @MainActor () -> Void) -> Void
    ) {
        self.redrawCoverGeneration &+= 1
        let generation = self.redrawCoverGeneration
        let cover = self.redrawCover ?? Self.makeRedrawCover()
        cover.frame = self.bounds
        self.addSubview(cover, positioned: .above, relativeTo: surface)
        self.redrawCover = cover
        self.coveredSurface = surface
        waitForRedraw { [weak self] in
            self?.removeRedrawCover(generation: generation)
        }
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.redrawCoverTimeout)
            self?.removeRedrawCover(generation: generation)
        }
    }

    override func willRemoveSubview(_ subview: NSView) {
        super.willRemoveSubview(subview)
        // The video left for another container before it redrew here.
        if subview === self.coveredSurface {
            self.removeRedrawCover(generation: self.redrawCoverGeneration)
        }
    }

    private func removeRedrawCover(generation: Int) {
        guard generation == self.redrawCoverGeneration, let cover = self.redrawCover else { return }
        self.redrawCover = nil
        self.coveredSurface = nil
        cover.removeFromSuperview()
    }

    private static func makeRedrawCover() -> NSView {
        let cover = NSView()
        cover.wantsLayer = true
        cover.layer?.backgroundColor = NSColor.black.cgColor
        cover.autoresizingMask = [.width, .height]
        return cover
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
