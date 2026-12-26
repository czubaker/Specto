import Observation
import SwiftUI

/// YouTube's cookie question, for viewers in Europe who are not signed in.
///
/// On their first video YouTube lays a dialog over the page ("Before you continue to YouTube")
/// and pauses the player until it is answered. The player shows only the video, so the dialog is
/// invisible and the video just stays paused. This notices the wait, and on request shows the
/// page as it is, over the whole screen, so the viewer can answer YouTube themselves. Specto
/// never answers for them.
@MainActor
@Observable
final class CookieChoice {
    static let shared = CookieChoice()

    /// YouTube is holding the video until its question is answered.
    private(set) var isWaiting = false

    /// The page with the question is on screen.
    private(set) var isShowingQuestion = false

    /// Asked of the page: the dialog is there, and no answer is stored yet (`SOCS` is the cookie
    /// YouTube keeps the answer in).
    private static let isWaitingScript = """
    (function() {
        return !!document.querySelector('ytd-consent-bump-v2-lightbox') && !/(^|;\\s*)SOCS=/.test(document.cookie);
    })();
    """

    /// Checks the page every second or so while a signed-out viewer has `videoId` open, until the
    /// web player has played it for a few seconds: YouTube asks before a video starts. Ends with
    /// the task it is called from.
    func watch(videoId: String, player: YouTubePlayerService) async {
        defer {
            self.isWaiting = false
        }
        var checksWhilePlaying = 0
        while !Task.isCancelled, checksWhilePlaying < 4 {
            // Only the web player's page asks; it may yet take over from Specto's own player.
            if player.currentVideo?.videoId == videoId,
               MobilePlaybackController.shared.engine == .web || self.isShowingQuestion,
               let webView = YouTubeWatchWebView.shared.webView
            {
                let waiting = await (try? webView.evaluateJavaScript(Self.isWaitingScript)) as? Bool ?? false
                guard !Task.isCancelled else { return }
                if self.isShowingQuestion, !waiting {
                    self.questionAnswered(player: player)
                }
                self.isWaiting = waiting
                let isPlaying = !waiting && !self.isShowingQuestion && player.isPlaying && !player.isShowingAd
                checksWhilePlaying = isPlaying ? checksWhilePlaying + 1 : 0
            } else {
                self.isWaiting = false
                checksWhilePlaying = 0
            }
            try? await Task.sleep(for: .milliseconds(1200))
        }
    }

    /// Shows the page itself, with YouTube's dialog, over the whole screen.
    func showQuestion(player: YouTubePlayerService) {
        guard self.isWaiting, let webView = YouTubeWatchWebView.shared.webView else { return }
        self.isShowingQuestion = true
        (webView as? ScrollForwardingWebView)?.showsWholePage = true
        webView.evaluateJavaScript(YouTubeWatchWebView.revealInterstitialScript, completionHandler: nil)
        YouTubeVideoWindowController.shared.setFullScreen(true, for: player)
    }

    /// The viewer closed the page without answering.
    func dismissQuestion(player: YouTubePlayerService) {
        guard self.isShowingQuestion else { return }
        self.restoreVideo(player: player)
    }

    private func questionAnswered(player: YouTubePlayerService) {
        self.isWaiting = false
        self.restoreVideo(player: player)
    }

    /// The page was shown whole; loading it again brings back the video alone.
    private func restoreVideo(player: YouTubePlayerService) {
        self.isShowingQuestion = false
        (YouTubeWatchWebView.shared.webView as? ScrollForwardingWebView)?.showsWholePage = false
        YouTubeVideoWindowController.shared.setFullScreen(false, for: player)
        player.reloadCurrentVideo()
        // A video the page held paused reloads only once it is asked to play.
        player.resume()
    }
}
