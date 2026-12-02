import Foundation

// MARK: - Window Actions

/// What the Full View and Picture in Picture controls do, wherever they sit:
/// on the bar, in the toolbar, or in the video settings menu.
extension YouTubePlayerService {
    /// Opens or closes full view: the watch page's video full screen in the
    /// main window (ADR-0066), or the floating window's full screen while
    /// the video plays there. Ignored while that window's full screen is
    /// still opening or closing.
    func openFullView() {
        let fullView = YouTubeFullView.shared
        if self.surfaceLocation == .inline, fullView.isActive || fullView.isAvailable {
            fullView.toggle()
        } else {
            YouTubeVideoWindowController.shared.toggleFullView(for: self)
        }
    }

    /// Pops the video out to the floating window, or docks it back. Leaves
    /// full view first: the video can't be in both.
    func togglePictureInPicture() {
        guard !self.isWindowFullscreen else { return }
        YouTubeFullView.shared.exit()
        if self.surfaceLocation == .floating {
            self.requestPopIn()
        } else {
            self.popOutToWindow()
        }
    }
}
