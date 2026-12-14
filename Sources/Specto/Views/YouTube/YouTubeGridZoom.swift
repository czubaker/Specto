import SwiftUI

// MARK: - YouTubeGridZoom

/// Zoom for YouTube's video and playlist grids: View → Zoom In (⌘+, also ⌘=)
/// and Zoom Out (⌘−), also in the account menu, and a pinch. It applies on every
/// grid page (Home, Subscriptions, Explore, channels, playlists, History) but
/// not the watch page, Search, or Shorts, and never changes the rest of the
/// app's scale.
enum YouTubeGridZoom {
    /// The sizes zoom steps through, relative to the standard cards.
    static let levels: [Double] = [0.7, 0.8, 0.9, 1, 1.15, 1.3, 1.5, 1.75, 2]
    static let standard: Double = 1

    /// The next larger level, or nil at the largest.
    static func zoomedIn(from zoom: Double) -> Double? {
        self.levels.first { $0 > zoom + 0.001 }
    }

    /// The next smaller level, or nil at the smallest.
    static func zoomedOut(from zoom: Double) -> Double? {
        self.levels.last { $0 < zoom - 0.001 }
    }

    /// The level closest to a stored value, so an out-of-range or stale value
    /// still lands on a step.
    static func level(nearest zoom: Double) -> Double {
        self.levels.min { abs($0 - zoom) < abs($1 - zoom) } ?? self.standard
    }

    // MARK: Layout

    /// The adaptive grid every YouTube card page uses, scaled. Cards sit at
    /// the top of their row (a grid centres each cell in its row by default),
    /// so a card's thumbnail never drops when its neighbour is taller.
    static func columns(zoom: Double) -> [GridItem] {
        [GridItem(.adaptive(minimum: 210 * zoom, maximum: 320 * zoom), spacing: 16, alignment: .top)]
    }

    /// The narrower grid of a channel's vertical Shorts cards, scaled.
    static func shortsColumns(zoom: Double) -> [GridItem] {
        [GridItem(.adaptive(minimum: 150 * zoom, maximum: 220 * zoom), spacing: 14, alignment: .top)]
    }

    /// Rail cards match the music video card width at the standard zoom.
    static func railCardWidth(zoom: Double) -> CGFloat {
        284 * zoom
    }

    /// Two decode sizes: the standard one up to 1×, and double above it, so
    /// stepping through the larger levels reuses the images already decoded
    /// instead of decoding the grid again at every step.
    static func thumbnailSize(zoom: Double) -> CGSize {
        zoom > 1 ? CGSize(width: 640, height: 360) : CGSize(width: 320, height: 180)
    }

    // MARK: Where It Applies

    /// Whether the page on screen is a card grid that zoom changes.
    @MainActor
    static func isGridOnScreen(selection: YouTubeNavigationItem?) -> Bool {
        guard SettingsManager.shared.appSource == .video else { return false }
        if let top = YouTubePageRefresh.shared.store?.navigationPath.last {
            return self.isGridPage(top)
        }
        return selection.map(self.isGridPage) ?? false
    }

    static func isGridPage(_ route: YouTubeRoute) -> Bool {
        switch route {
        case .channel, .playlist: true
        case .watch: false
        }
    }

    static func isGridPage(_ item: YouTubeNavigationItem) -> Bool {
        switch item {
        case .home, .subscriptions, .explore, .likedVideos, .watchLater, .playlists, .history: true
        case .search, .shorts: false
        }
    }

    // MARK: Actions

    @MainActor
    static func zoomIn() {
        let settings = SettingsManager.shared
        guard let level = self.zoomedIn(from: settings.youtubeGridZoom) else { return }
        withAnimation(AppAnimation.standard) { settings.youtubeGridZoom = level }
    }

    @MainActor
    static func zoomOut() {
        let settings = SettingsManager.shared
        guard let level = self.zoomedOut(from: settings.youtubeGridZoom) else { return }
        withAnimation(AppAnimation.standard) { settings.youtubeGridZoom = level }
    }

    /// A pinch's step, if it made one.
    @MainActor
    static func apply(_ step: YouTubeGridZoomPinchSteps.Step?) {
        switch step {
        case .zoomIn: self.zoomIn()
        case .zoomOut: self.zoomOut()
        case nil: break
        }
    }

    @MainActor
    static func resetZoom() {
        withAnimation(AppAnimation.standard) { SettingsManager.shared.youtubeGridZoom = self.standard }
    }
}

// MARK: - YouTubeGridZoomPinchSteps

/// A pinch as zoom steps: one each time the fingers have spread or closed by
/// a quarter since the last step, so a long pinch walks through the levels
/// and a small one does nothing.
struct YouTubeGridZoomPinchSteps: Equatable {
    enum Step: Equatable {
        case zoomIn
        case zoomOut
    }

    static let ratio: CGFloat = 1.25

    /// The pinch's size at its last step, 1 between pinches.
    private(set) var lastStep: CGFloat = 1

    /// `magnification` is the pinch's size so far, 1 where it began.
    mutating func step(magnification: CGFloat) -> Step? {
        guard magnification > 0 else { return nil }
        let change = magnification / self.lastStep
        if change >= Self.ratio {
            self.lastStep = magnification
            return .zoomIn
        }
        if change <= 1 / Self.ratio {
            self.lastStep = magnification
            return .zoomOut
        }
        return nil
    }

    /// The pinch ended or was cancelled: the next one starts from 1.
    mutating func end() {
        self.lastStep = 1
    }
}

// MARK: - YouTubeGridZoomPinchTaps

/// Whether a tap should be let through, around a pinch on a grid.
///
/// On a touch screen a pinch often has one finger resting on a card. When the
/// fingers lift, that finger's touch ends as a tap, and the card opened its
/// video at the end of a zoom (seen on the iPad, 2026-12-14). A tap that lands
/// while a pinch is on, or just after one, is the pinch's own and opens
/// nothing. A trackpad pinch on the Mac has no finger on a card and no tap.
@MainActor
final class YouTubeGridZoomPinchTaps {
    static let shared = YouTubeGridZoomPinchTaps()

    /// How long after a pinch a tap still counts as its own: the fingers lift
    /// one after the other, the second within a moment of the first.
    static let grace: Duration = .milliseconds(350)

    private var isPinching = false
    private var endedAt: ContinuousClock.Instant?
    private let now: () -> ContinuousClock.Instant

    init(now: @escaping () -> ContinuousClock.Instant = { ContinuousClock.now }) {
        self.now = now
    }

    func pinchChanged() {
        self.isPinching = true
    }

    func pinchEnded() {
        guard self.isPinching else { return }
        self.isPinching = false
        self.endedAt = self.now()
    }

    /// A tap now belongs to a pinch, and should do nothing.
    var swallowsTap: Bool {
        if self.isPinching {
            return true
        }
        guard let endedAt = self.endedAt else { return false }
        return self.now() - endedAt < Self.grace
    }
}

// MARK: - YouTubeGridZoomPinch

extension View {
    /// A pinch steps the grid zoom, as ⌘+ and ⌘− do: on the trackpad on the
    /// Mac, with two fingers on the iPad. It runs beside the page's own
    /// gestures, so scrolling, the rails' sideways scroll and clicks are as
    /// they were. The Mac reads the trackpad's own pinch events, which reach
    /// the app whatever view the pointer is over; a `MagnifyGesture` on the
    /// pages' container would have to get them through each page's scroll
    /// view, which was not shown to work.
    func youtubeGridZoomPinch(isEnabled: Bool) -> some View {
        self.modifier(YouTubeGridZoomPinch(isEnabled: isEnabled))
    }
}

// MARK: - YouTubeGridZoomPinch

private struct YouTubeGridZoomPinch: ViewModifier {
    let isEnabled: Bool

    #if os(macOS)
        func body(content: Content) -> some View {
            // The trackpad's pinch, read as it arrives (`YouTubeGridZoomTrackpadPinch`).
            content.background {
                YouTubeGridZoomTrackpadPinch(isEnabled: self.isEnabled)
            }
        }
    #else
        @State private var steps = YouTubeGridZoomPinchSteps()
        /// A pinch is on. SwiftUI puts it back when the pinch ends and when it's
        /// cancelled (the system takes the touches, the window narrows), where
        /// `onEnded` isn't called: a step left from a cancelled pinch made the
        /// next one zoom before the fingers moved.
        @GestureState private var isPinching = false

        func body(content: Content) -> some View {
            content.simultaneousGesture(
                MagnifyGesture()
                    .updating(self.$isPinching) { _, isPinching, _ in
                        isPinching = true
                    }
                    .onChanged { value in
                        YouTubeGridZoomPinchTaps.shared.pinchChanged()
                        YouTubeGridZoom.apply(self.steps.step(magnification: value.magnification))
                    }
                    .onEnded { _ in
                        self.end()
                    },
                isEnabled: self.isEnabled
            )
            .onChange(of: self.isPinching) { _, isPinching in
                if !isPinching {
                    self.end()
                }
            }
            // A grid taken away mid-pinch gets neither call above, and the taps
            // would stay swallowed until another pinch ended.
            .onDisappear {
                self.end()
            }
        }

        private func end() {
            self.steps.end()
            YouTubeGridZoomPinchTaps.shared.pinchEnded()
        }
    #endif
}

// MARK: - YouTubeGridZoomCommands

/// View → Zoom In, Zoom Out, and Actual Size, enabled while a YouTube card
/// grid is on screen. ⌘0 already shows the main window, so Actual Size has no
/// shortcut.
struct YouTubeGridZoomCommands: Commands {
    let isGridOnScreen: Bool
    let zoom: Double

    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Divider()
            Button(String(localized: "Zoom In")) {
                YouTubeGridZoom.zoomIn()
            }
            .keyboardShortcut("+", modifiers: .command)
            .disabled(!self.isGridOnScreen || YouTubeGridZoom.zoomedIn(from: self.zoom) == nil)

            Button(String(localized: "Zoom Out")) {
                YouTubeGridZoom.zoomOut()
            }
            .keyboardShortcut("-", modifiers: .command)
            .disabled(!self.isGridOnScreen || YouTubeGridZoom.zoomedOut(from: self.zoom) == nil)

            Button(String(localized: "Actual Size")) {
                YouTubeGridZoom.resetZoom()
            }
            .disabled(!self.isGridOnScreen || self.zoom == YouTubeGridZoom.standard)
        }
    }
}

// MARK: - Equals Shortcut

extension View {
    /// ⌘= zooms in too, as in Safari: a menu matches ⌘+ only with Shift held,
    /// and = is the same key without it. Active while a grid is on screen.
    func youtubeGridZoomEqualsShortcut(isEnabled: Bool) -> some View {
        self.background {
            Button(String(localized: "Zoom In")) {
                YouTubeGridZoom.zoomIn()
            }
            .keyboardShortcut("=", modifiers: .command)
            .disabled(!isEnabled)
            .frame(width: 0, height: 0)
            .opacity(0)
            .accessibilityHidden(true)
        }
    }
}
