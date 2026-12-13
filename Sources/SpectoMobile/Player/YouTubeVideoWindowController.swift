import Observation
import SwiftUI

/// The full screen player of the iPhone and iPad app.
///
/// On the Mac the class of this name owns the separate video window, and the player asks it to
/// toggle "Full view" when YouTube's own full screen button is pressed. Here the same request
/// puts the video over the whole screen, which `RootView` shows while `isFullScreen` is on.
@MainActor
@Observable
final class YouTubeVideoWindowController {
    static let shared = YouTubeVideoWindowController()

    /// Whether the video covers the whole screen.
    private(set) var isFullScreen = false

    func toggleFullView(for player: YouTubePlayerService) {
        self.setFullScreen(!self.isFullScreen, for: player)
    }

    func setFullScreen(_ fullScreen: Bool, for player: YouTubePlayerService) {
        guard fullScreen != self.isFullScreen else { return }
        guard !fullScreen || player.currentVideo != nil else { return }
        self.isFullScreen = fullScreen
        player.windowFullscreenPhase = .settled(isFullScreen: fullScreen)
    }
}
