import SwiftUI

// MARK: - YouTubePlayerBar on Mac and iPad

/// What the YouTube player bar reads differently on the Mac and on an iPad, where the iPhone and
/// iPad app shows the bar in a wide window (ADR-0078).
extension YouTubePlayerBar {
    /// The window's background, which the fade under the bar ends in.
    static var windowBackground: Color {
        #if os(macOS)
            Color(nsColor: .windowBackgroundColor)
        #else
            Color(uiColor: .systemBackground)
        #endif
    }

    /// What leaving a playing video's page does, which decides whether the slot waits under it.
    static func leaveBehavior(settings: SettingsManager) -> YouTubeLeaveVideoBehavior {
        #if os(macOS)
            settings.youtubeLeaveVideoBehavior
        #else
            // Not the setting: the iPad's window decides (`YouTubePlayerBarPlace`).
            PlayerBarPlace.shared.leaveBehavior
        #endif
    }

    /// The main window's full view is open (ADR-0066). The iPad's full screen player covers the
    /// bar, so there it is never open under it.
    static var isInFullView: Bool {
        #if os(macOS)
            YouTubeFullView.shared.isActive
        #else
            false
        #endif
    }

    #if os(iOS)
        /// The items the iPad's bar leaves out. Its volume is the device's buttons; AirPlay and
        /// Picture in Picture are the video page's own (the bar's is the Mac's pop-out window);
        /// Float on Top is a Mac window level; Share, Save to Playlist and Sleep Timer are built
        /// of the Mac's menus and pickers.
        static let leftOutOnIPad: Set<YouTubePlayerBarItem> = [
            .volume, .volumeSlider, .airPlay, .pictureInPicture, .floatOnTop, .share, .saveToPlaylist, .sleepTimer,
        ]
    #endif
}
