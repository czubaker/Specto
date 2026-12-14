import SwiftUI

// MARK: - LinkedText

/// Text from YouTube with its links and timestamps made tappable, as the Mac shows a comment or
/// a channel's description (`YouTubeLinkedText`): a timestamp seeks the video, in whichever
/// player plays it; a link to a YouTube video, channel or playlist opens it in the app, as a
/// link from outside does (`AppRouter.open(url:)`); any other link leaves for the browser.
struct LinkedText: View {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let text: String
    /// Timestamps up to this many seconds seek the video; 0 where the text has no video.
    var duration: TimeInterval = 0
    /// Run before a link opens a page of the app, by a sheet that has to go first.
    var beforeNavigating: (() -> Void)?

    var body: some View {
        Text(YouTubeLinkedText.attributed(self.text, duration: self.duration))
            .environment(\.openURL, OpenURLAction { url in
                if let seconds = YouTubeLinkedText.seekSeconds(from: url) {
                    self.player.seek(to: seconds)
                    return .handled
                }
                if URLHandler.parse(url) != nil {
                    self.beforeNavigating?()
                    self.router.open(url: url, player: self.player, auth: self.authService)
                    return .handled
                }
                return .systemAction
            })
    }
}
