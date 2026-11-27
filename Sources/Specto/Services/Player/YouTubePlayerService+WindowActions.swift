import Foundation

// MARK: - Window Actions

/// What the Full View and Picture in Picture controls do, wherever they sit:
/// on the bar, in the toolbar, or in the video settings menu.
extension YouTubePlayerService {
    /// Pops the video out and makes it full screen, or toggles full screen
    /// on the floating window; ignored while full screen is still opening or
    /// closing.
    func openFullView() {
        YouTubeVideoWindowController.shared.toggleFullView(for: self)
    }

    /// Pops the video out to the floating window, or docks it back.
    func togglePictureInPicture() {
        guard !self.isWindowFullscreen else { return }
        if self.surfaceLocation == .floating {
            self.requestPopIn()
        } else {
            self.popOutToWindow()
        }
    }
}
