import SwiftUI
import UIKit

// MARK: - SidewaysFullScreen

/// An iPhone turned sideways on a video's page opens the video over the whole screen, and turned
/// upright again goes back to the page, as YouTube's own app does. Both players go the same way:
/// it is the full screen button's own request (`YouTubeVideoWindowController`).
///
/// Only where turning the phone means the video:
/// - on a video's page that is up, showing the video that plays, with nothing over it (a sheet
///   of comments stays what is on screen);
/// - not on the music player's page, whose cover has no full screen, and not for a short, which
///   is upright already. The Shorts tab is not a video's page, so nothing happens there;
/// - not on an iPad, in a narrow window or a wide one: its window is not the way it is held.
///
/// With the system's rotation lock on, iOS reports no turn, so the phone stays on the page; the
/// full screen button works as before. Going back needs a turn from sideways to upright, so full
/// screen opened by its button with the phone upright stays until the button or a real turn.
struct SidewaysFullScreen: ViewModifier {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player

    /// The phone was last seen sideways: only then is upright a turn back.
    @State private var wasSideways = false

    func body(content: Content) -> some View {
        if UIDevice.current.userInterfaceIdiom == .phone {
            content
                .task {
                    UIDevice.current.beginGeneratingDeviceOrientationNotifications()
                }
                .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
                    self.turned(to: UIDevice.current.orientation)
                }
        } else {
            content
        }
    }

    private func turned(to orientation: UIDeviceOrientation) {
        let fullScreen = YouTubeVideoWindowController.shared
        if orientation.isLandscape {
            // Only the turn itself opens the video: left by its button with the phone still
            // sideways, full screen stays closed until the phone has been upright again.
            let turnedSideways = !self.wasSideways
            self.wasSideways = true
            if turnedSideways, !fullScreen.isFullScreen, self.isOnVideoPage {
                fullScreen.setFullScreen(true, for: self.player)
            }
        } else if orientation == .portrait {
            // Lying flat or upside down says nothing about where the viewer wants the video.
            let turnedBack = self.wasSideways
            self.wasSideways = false
            if turnedBack, fullScreen.isFullScreen, !CookieChoice.shared.isShowingQuestion {
                fullScreen.setFullScreen(false, for: self.player)
            }
        }
    }

    /// A video's page is what the viewer looks at, and its video is the one playing.
    private var isOnVideoPage: Bool {
        guard UIApplication.shared.applicationState == .active,
              self.router.isWatchPagePresented,
              let video = self.router.watchedVideo,
              !video.isShort,
              self.player.currentVideo?.videoId == video.videoId,
              PlayerPageChoice.shared.page(for: video.videoId) == .video
        else { return false }
        return Self.pagesPresented == 1
    }

    /// How many pages are presented over the app's root, one over the other: the video's page is
    /// the first, and a sheet over it (comments, a playlist picker) a second.
    private static var pagesPresented: Int {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first { $0.activationState == .foregroundActive }
        var count = 0
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed {
            count += 1
            top = presented
        }
        return count
    }
}
