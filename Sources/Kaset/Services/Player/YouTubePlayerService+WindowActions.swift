import Foundation

// MARK: - Window Actions

/// What the Full View and Picture in Picture controls do, wherever they sit:
/// on the bar, in the toolbar, or in the video settings menu.
extension YouTubePlayerService {
    /// Pops the video out and makes it full screen, or toggles full screen
    /// on the floating window.
    func openFullView() {
        if self.surfaceLocation == .inline {
            self.popOutToWindow()
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(250))
                YouTubeVideoWindowController.shared.toggleFullscreen(returnInlineOnExit: true)
            }
        } else {
            YouTubeVideoWindowController.shared.toggleFullscreen()
        }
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
