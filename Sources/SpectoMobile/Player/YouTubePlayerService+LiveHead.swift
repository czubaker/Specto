import Foundation

// MARK: - Live head

extension YouTubePlayerService {
    /// The bar's Live: to the broadcast's head. The web player goes by YouTube's own call for it,
    /// which lands where the stream can play; a seek to the window's end is the fallback, and
    /// the own player's way. The script is the Mac's (`YouTubeWatchWebView.seekToLiveHeadScript`).
    func seekToLiveHead() {
        guard !self.isShowingAd else { return }
        let controller = MobilePlaybackController.shared
        guard controller.engine == .web, let webView = controller.webView else {
            self.seek(to: self.duration)
            return
        }
        let videoId = self.currentVideo?.videoId
        webView.evaluateJavaScript(YouTubeWatchWebView.seekToLiveHeadScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, result as? Bool != true, self.currentVideo?.videoId == videoId else { return }
                self.seek(to: self.duration)
            }
        }
    }
}
