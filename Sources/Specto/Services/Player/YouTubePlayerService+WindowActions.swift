import Foundation

// MARK: - Window Actions

/// What the Full View and Picture in Picture controls do, wherever they sit:
/// on the bar, in the toolbar, or in the video settings menu.
extension YouTubePlayerService {
    /// Opens or closes full view: the main window's full screen, where the
    /// watch page's video fills the screen (ADR-0066), or the floating
    /// window's full screen while the video plays there or in the player bar
    /// (ADR-0073). Ignored while that window's full screen is still opening
    /// or closing.
    func openFullView() {
        #if os(macOS)
            let fullView = YouTubeFullView.shared
            if self.surfaceLocation == .inline, fullView.isActive || fullView.isAvailable {
                fullView.toggle()
                return
            }
        #endif
        YouTubeVideoWindowController.shared.toggleFullView(for: self)
    }

    /// Pops the video out to the floating window, or docks it back. A full
    /// screen main window stays full screen, showing the watch page as usual.
    /// A video in the system's Picture in Picture window leaves it for the
    /// floating window: the two never show it at once (ADR-0085).
    func togglePictureInPicture() {
        guard !self.isWindowFullscreen else { return }
        if self.surfaceLocation == .floating {
            self.requestPopIn()
        } else {
            #if os(macOS)
                self.leaveSystemPictureInPicture()
            #endif
            self.popOutToWindow()
        }
    }
}
