import SwiftUI

// MARK: - IPadGridZoom

/// The Mac's grid zoom (`YouTubeGridZoom`) in a window with the Mac's player bar: the Mac's card
/// sizes, and the zoom its View menu and account menu step through, kept in the same setting.
/// Zoom In and Zoom Out are offered over a grid that zooms, as on the Mac: never on YouTube
/// Music, over Search's results or on the video's page. The grids say while they're on screen.
@MainActor
@Observable
final class IPadGridZoom {
    static let shared = IPadGridZoom()

    /// The grids that zoom, on screen now (`VideoGrid`).
    private var gridsOnScreen: Set<UUID> = []

    func gridAppeared(_ id: UUID) {
        self.gridsOnScreen.insert(id)
    }

    func gridDisappeared(_ id: UUID) {
        self.gridsOnScreen.remove(id)
    }

    /// A grid that zooms is what the window shows.
    func isGridOnScreen(router: AppRouter) -> Bool {
        PlayerBarPlace.shared.hasPlayerBar
            && !SettingsManager.shared.showsMusic
            && !router.isWatchPagePresented
            && !self.gridsOnScreen.isEmpty
    }

    func canZoomIn(router: AppRouter) -> Bool {
        self.isGridOnScreen(router: router) && YouTubeGridZoom.zoomedIn(from: SettingsManager.shared.youtubeGridZoom) != nil
    }

    func canZoomOut(router: AppRouter) -> Bool {
        self.isGridOnScreen(router: router) && YouTubeGridZoom.zoomedOut(from: SettingsManager.shared.youtubeGridZoom) != nil
    }
}

// MARK: - IPadZoomingGrid

extension View {
    /// A grid that follows the grid zoom in a window with the Mac's player bar: it tells
    /// `IPadGridZoom` while it's on screen, so Zoom In and Zoom Out are offered over it, and a
    /// pinch on it steps the zoom. `zooms` false leaves it out, as Search's results are.
    func iPadZoomingGrid(_ zooms: Bool = true) -> some View {
        self.modifier(IPadZoomingGrid(zooms: zooms))
    }
}

// MARK: - IPadZoomingGrid

private struct IPadZoomingGrid: ViewModifier {
    let zooms: Bool

    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared
    /// This grid, among those on screen that zoom.
    @State private var id = UUID()

    func body(content: Content) -> some View {
        content
            .modifier(IPadGridPinch(isEnabled: self.zooms && self.playerBarPlace.hasPlayerBar && !self.settings.showsMusic))
            .onAppear {
                if self.zooms {
                    IPadGridZoom.shared.gridAppeared(self.id)
                }
            }
            .onDisappear {
                IPadGridZoom.shared.gridDisappeared(self.id)
            }
    }
}

// MARK: - IPadGridPinch

/// A pinch on a grid steps its zoom, a step each time the fingers have spread or closed by a
/// quarter since the last one, as the Mac's ⌘+ and ⌘− do.
struct IPadGridPinch: ViewModifier {
    let isEnabled: Bool

    /// The pinch's size at its last step, 1 between pinches.
    @State private var lastStep: CGFloat = 1
    /// A pinch is on. SwiftUI puts it back when the pinch ends and when it's cancelled (the
    /// system takes the touches, the window narrows), where `onEnded` isn't called: a step
    /// left from a cancelled pinch made the next one zoom before the fingers moved.
    @GestureState private var isPinching = false

    private static let step: CGFloat = 1.25

    func body(content: Content) -> some View {
        content.simultaneousGesture(
            MagnifyGesture()
                .updating(self.$isPinching) { _, isPinching, _ in
                    isPinching = true
                }
                .onChanged { value in
                    let ratio = value.magnification / self.lastStep
                    if ratio >= Self.step {
                        YouTubeGridZoom.zoomIn()
                        self.lastStep = value.magnification
                    } else if ratio <= 1 / Self.step {
                        YouTubeGridZoom.zoomOut()
                        self.lastStep = value.magnification
                    }
                }
                .onEnded { _ in
                    self.lastStep = 1
                },
            isEnabled: self.isEnabled
        )
        .onChange(of: self.isPinching) { _, isPinching in
            if !isPinching {
                self.lastStep = 1
            }
        }
    }
}

// MARK: - IPadGridZoomCommands

/// View → Zoom In (⌘+, also ⌘=), Zoom Out (⌘−) and Actual Size, as the Mac's
/// `YouTubeGridZoomCommands`, in a window with the Mac's player bar.
struct IPadGridZoomCommands: View {
    let router: AppRouter

    var body: some View {
        let zoom = IPadGridZoom.shared
        Button(String(localized: "Zoom In")) {
            YouTubeGridZoom.zoomIn()
        }
        .keyboardShortcut("+", modifiers: .command)
        .disabled(!zoom.canZoomIn(router: self.router))

        Button(String(localized: "Zoom Out")) {
            YouTubeGridZoom.zoomOut()
        }
        .keyboardShortcut("-", modifiers: .command)
        .disabled(!zoom.canZoomOut(router: self.router))

        Button(String(localized: "Actual Size")) {
            YouTubeGridZoom.resetZoom()
        }
        .disabled(!zoom.isGridOnScreen(router: self.router) || SettingsManager.shared.youtubeGridZoom == YouTubeGridZoom.standard)
    }
}

// MARK: - IPadGridZoomCheck

#if DEBUG
    /// `-SpectoZoomCheck <seconds>`: the grid zoom's steps without a keyboard or a pinch, that long
    /// apart, in a wide window on YouTube: in twice, out four times, then back to the level it
    /// found. `-SpectoTraceGrid YES` has each grid log its columns as they change.
    @MainActor
    enum IPadGridZoomCheck {
        static func runIfAsked(router: AppRouter) async {
            let seconds = UserDefaults.standard.double(forKey: "SpectoZoomCheck")
            guard seconds > 0 else { return }
            do {
                try await Task.sleep(for: .seconds(seconds))
                let settings = SettingsManager.shared
                let found = settings.youtubeGridZoom
                let steps: [(String, () -> Void)] = [
                    ("zoom in", { YouTubeGridZoom.zoomIn() }),
                    ("zoom in", { YouTubeGridZoom.zoomIn() }),
                    ("zoom out", { YouTubeGridZoom.zoomOut() }),
                    ("zoom out", { YouTubeGridZoom.zoomOut() }),
                    ("zoom out", { YouTubeGridZoom.zoomOut() }),
                    ("zoom out", { YouTubeGridZoom.zoomOut() }),
                    ("back", { settings.youtubeGridZoom = found }),
                ]
                for (name, step) in steps {
                    let canZoom = IPadGridZoom.shared.isGridOnScreen(router: router)
                    step()
                    DiagnosticsLogger.ui.info(
                        "Test run: \(name, privacy: .public), zoom \(settings.youtubeGridZoom, privacy: .public), offered \(canZoom, privacy: .public)"
                    )
                    try await Task.sleep(for: .seconds(seconds))
                }
            } catch {
                return
            }
        }

        static var tracesGrid: Bool {
            UserDefaults.standard.bool(forKey: "SpectoTraceGrid")
        }
    }
#endif
