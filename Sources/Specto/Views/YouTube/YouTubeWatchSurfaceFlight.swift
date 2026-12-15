import AppKit
import SwiftUI

// MARK: - YouTubeWatchSurfaceFlight

/// The video on its way between the watch page and the player bar's slot (ADR-0073): one
/// short move, either way, the video playing as it goes.
///
/// It flies in an overlay at the root of the main window's content
/// (`YouTubeWatchSurfaceFlightOverlay`), which SwiftUI draws above the pages and the bar: the
/// bar's glass clips its slot, and a view added beside SwiftUI's own goes under them. The
/// web view keeps its size on the way and its host's bounds scale it, so the page lays
/// nothing out again until the video lands; then it takes the size of its new place, as it
/// always did (`YouTubeWatchContainerView.coverUntilRedrawn`). The display link moves it, one
/// step a frame, and stops the frame the move ends.
///
/// Not for the pop-out window (another window) or full view (no change of container), and
/// not with Reduce Motion: the video then shows in its new place at once, as before.
@MainActor
final class YouTubeWatchSurfaceFlight: NSObject {
    /// Where the video lands.
    let destination: YouTubeWatchContainerView
    private weak var surface: NSView?
    private let start: CGRect
    private let end: CGRect
    private let landed: @MainActor () -> Void
    private var link: CADisplayLink?
    private var began: CFTimeInterval?
    private var hasLanded = false

    /// How long the move takes, as on the iPad (0.38 s into its mini player).
    static let duration: CFTimeInterval = 0.38

    /// How long the overlay may take to show its host before the video lands without moving.
    private static let takeOffTimeout: Duration = .milliseconds(250)

    private init(
        destination: YouTubeWatchContainerView,
        surface: NSView,
        start: CGRect,
        end: CGRect,
        landed: @escaping @MainActor () -> Void
    ) {
        self.destination = destination
        self.surface = surface
        self.start = start
        self.end = end
        self.landed = landed
    }

    /// Starts moving `surface` from where `departure` was to `destination`, and calls
    /// `landed` when it's there. Nil where the video doesn't move this way.
    static func start(
        surface: NSView,
        from departure: YouTubeWatchContainerView.Departure,
        to destination: YouTubeWatchContainerView,
        landed: @escaping @MainActor () -> Void
    ) -> YouTubeWatchSurfaceFlight? {
        let stage = YouTubeWatchSurfaceFlightStage.shared
        guard let window = destination.window, window === departure.window,
              stage.hasOverlay(in: window),
              YouTubeWatchContainerView.movesBetween(
                  fromPlayerBarSlot: departure.isPlayerBarSlot,
                  toPlayerBarSlot: destination.isPlayerBarSlot
              ),
              !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion,
              let contentView = window.contentView,
              destination.bounds.width > 1, destination.bounds.height > 1,
              departure.frameInWindow.width > 1, departure.frameInWindow.height > 1
        else { return nil }

        let start = Self.topLeftRect(departure.frameInWindow, in: contentView)
        let end = Self.topLeftRect(destination.convert(destination.bounds, to: nil), in: contentView)
        let flight = YouTubeWatchSurfaceFlight(
            destination: destination,
            surface: surface,
            start: start,
            end: end,
            landed: landed
        )
        stage.begin(for: flight, frame: start, sourceSize: departure.frameInWindow.size) { [weak flight] host in
            flight?.takeOff(in: host)
        }
        // An overlay that doesn't show its host in time: the video lands at once.
        Task { @MainActor [weak flight] in
            try? await Task.sleep(for: Self.takeOffTimeout)
            guard let flight, flight.link == nil else { return }
            flight.land()
        }
        return flight
    }

    /// The host is on screen: the video goes into it, and the move starts.
    private func takeOff(in host: YouTubeWatchSurfaceFlightHost) {
        guard !self.hasLanded, self.link == nil, let surface else { return }
        surface.removeFromSuperview()
        host.addSubview(surface)
        // Fixed on the way: the host's bounds scale it, and the container it lands in sizes it.
        surface.autoresizingMask = []
        host.needsLayout = true
        let link = host.displayLink(target: self, selector: #selector(self.step(_:)))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func step(_ link: CADisplayLink) {
        let now = link.targetTimestamp
        let began = self.began ?? now
        self.began = began
        let progress = min(1, max(0, (now - began) / Self.duration))
        YouTubeWatchSurfaceFlightStage.shared.frame = Self.frame(
            from: self.start,
            to: self.end,
            progress: Self.eased(progress)
        )
        if progress >= 1 {
            self.land()
        }
    }

    private func land() {
        guard !self.hasLanded else { return }
        self.hasLanded = true
        self.link?.invalidate()
        self.link = nil
        self.landed()
    }

    /// Ends the move: stops the display link and takes the overlay's host away, once the
    /// video has left it.
    func finish() {
        self.hasLanded = true
        self.link?.invalidate()
        self.link = nil
        YouTubeWatchSurfaceFlightStage.shared.end(for: self)
    }

    /// `rect`, in the window's coordinates, from the top left of its content, as SwiftUI's
    /// global coordinates are.
    private static func topLeftRect(_ rect: CGRect, in contentView: NSView) -> CGRect {
        let local = contentView.convert(rect, from: nil)
        guard !contentView.isFlipped else { return local }
        return CGRect(
            x: local.minX,
            y: contentView.bounds.height - local.maxY,
            width: local.width,
            height: local.height
        )
    }

    /// The frame `progress` of the way from `start` to `end`.
    static func frame(from start: CGRect, to end: CGRect, progress: Double) -> CGRect {
        CGRect(
            x: start.minX + (end.minX - start.minX) * progress,
            y: start.minY + (end.minY - start.minY) * progress,
            width: start.width + (end.width - start.width) * progress,
            height: start.height + (end.height - start.height) * progress
        )
    }

    /// Quick at first, settling at the end.
    static func eased(_ progress: Double) -> Double {
        1 - pow(1 - progress, 3)
    }
}

// MARK: - YouTubeWatchSurfaceFlightStage

/// What the flight overlay shows: the video's frame while it moves, and nothing otherwise.
/// Only the overlay reads it, so a step of the move lays out nothing else.
@MainActor
@Observable
final class YouTubeWatchSurfaceFlightStage {
    static let shared = YouTubeWatchSurfaceFlightStage()

    /// Where the video is, from the top left of the window's content; nil with no move.
    fileprivate(set) var frame: CGRect?
    /// The size the video had where it left, which its host keeps as its bounds.
    private(set) var sourceSize: CGSize = .zero

    @ObservationIgnored fileprivate var hostDidAppear: ((YouTubeWatchSurfaceFlightHost) -> Void)?
    /// The move the overlay shows; another's end leaves it alone.
    @ObservationIgnored private weak var owner: YouTubeWatchSurfaceFlight?
    /// The windows that hold the overlay.
    @ObservationIgnored private var overlayWindows: [ObjectIdentifier: Int] = [:]

    fileprivate func begin(
        for owner: YouTubeWatchSurfaceFlight,
        frame: CGRect,
        sourceSize: CGSize,
        hostDidAppear: @escaping (YouTubeWatchSurfaceFlightHost) -> Void
    ) {
        self.owner = owner
        self.sourceSize = sourceSize
        self.hostDidAppear = hostDidAppear
        self.frame = frame
    }

    fileprivate func end(for owner: YouTubeWatchSurfaceFlight) {
        guard self.owner === owner || self.owner == nil else { return }
        self.owner = nil
        self.hostDidAppear = nil
        self.frame = nil
    }

    fileprivate func hasOverlay(in window: NSWindow) -> Bool {
        (self.overlayWindows[ObjectIdentifier(window)] ?? 0) > 0
    }

    fileprivate func overlayDidEnter(_ window: NSWindow) {
        self.overlayWindows[ObjectIdentifier(window), default: 0] += 1
    }

    fileprivate func overlayDidLeave(_ window: NSWindow) {
        let key = ObjectIdentifier(window)
        let count = (self.overlayWindows[key] ?? 1) - 1
        self.overlayWindows[key] = count > 0 ? count : nil
    }
}

// MARK: - YouTubeWatchSurfaceFlightOverlay

/// The layer of the main window the video moves in, between the page and the bar.
struct YouTubeWatchSurfaceFlightOverlay: View {
    @State private var stage = YouTubeWatchSurfaceFlightStage.shared

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .topLeading) {
                // Tells the stage this window can show a move, whether or not one runs.
                YouTubeWatchSurfaceFlightAnchor()
                    .frame(width: 0, height: 0)
                if let frame = self.stage.frame {
                    let origin = proxy.frame(in: .global).origin
                    YouTubeWatchSurfaceFlightHostView(sourceSize: self.stage.sourceSize)
                        .frame(width: frame.width, height: frame.height)
                        .offset(x: frame.minX - origin.x, y: frame.minY - origin.y)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

// MARK: - YouTubeWatchSurfaceFlightHost

/// The view the video sits in while it moves: its bounds keep the size the video left with,
/// so AppKit scales the video to the frame SwiftUI gives it.
final class YouTubeWatchSurfaceFlightHost: NSView {
    var sourceSize: CGSize = .zero {
        didSet { self.needsLayout = true }
    }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        self.wantsLayer = true
        self.layer?.backgroundColor = NSColor.black.cgColor
        self.layer?.masksToBounds = true
    }

    @available(*, unavailable)
    required init?(coder _: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if self.window != nil {
            YouTubeWatchSurfaceFlightStage.shared.hostDidAppear?(self)
        }
    }

    override func layout() {
        super.layout()
        if self.sourceSize.width > 0, self.sourceSize.height > 0, self.bounds.size != self.sourceSize {
            self.setBoundsSize(self.sourceSize)
        }
        // The same slight overscan as in the containers, so the video's edges don't change.
        for subview in self.subviews {
            subview.frame = self.bounds.insetBy(dx: -1.5, dy: -1.5)
        }
    }
}

// MARK: - YouTubeWatchSurfaceFlightHostView

private struct YouTubeWatchSurfaceFlightHostView: NSViewRepresentable {
    let sourceSize: CGSize

    func makeNSView(context _: Context) -> YouTubeWatchSurfaceFlightHost {
        let host = YouTubeWatchSurfaceFlightHost()
        host.sourceSize = self.sourceSize
        return host
    }

    func updateNSView(_ nsView: YouTubeWatchSurfaceFlightHost, context _: Context) {
        nsView.sourceSize = self.sourceSize
    }
}

// MARK: - YouTubeWatchSurfaceFlightAnchor

/// An empty view that registers its window with the stage while it's in one.
private struct YouTubeWatchSurfaceFlightAnchor: NSViewRepresentable {
    func makeNSView(context _: Context) -> AnchorView {
        AnchorView()
    }

    func updateNSView(_: AnchorView, context _: Context) {}

    final class AnchorView: NSView {
        private weak var registeredWindow: NSWindow?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let stage = YouTubeWatchSurfaceFlightStage.shared
            if let registeredWindow, registeredWindow !== self.window {
                stage.overlayDidLeave(registeredWindow)
                self.registeredWindow = nil
            }
            if let window = self.window, self.registeredWindow == nil {
                stage.overlayDidEnter(window)
                self.registeredWindow = window
            }
        }
    }
}
