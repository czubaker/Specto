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
            // The Mac's pinch (`YouTubeGridZoomPinch`): a step for each quarter the fingers spread or close.
            .youtubeGridZoomPinch(isEnabled: self.zooms && self.playerBarPlace.hasPlayerBar && !self.settings.showsMusic)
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
