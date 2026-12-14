import Foundation

// MARK: - Live head

extension YouTubePlayerService {
    /// The bar's Live: to the broadcast's head. The web player goes by YouTube's own call for it,
    /// which lands where the stream can play; a seek to the window's end is the fallback, and
    /// the own player's way.
    func seekToLiveHead() {
        guard !self.isShowingAd else { return }
        let controller = MobilePlaybackController.shared
        guard controller.engine == .web, let webView = controller.webView else {
            self.seek(to: self.duration)
            return
        }
        let videoId = self.currentVideo?.videoId
        webView.evaluateJavaScript(Self.seekToLiveHeadScript) { [weak self] result, _ in
            Task { @MainActor in
                guard let self, result as? Bool != true, self.currentVideo?.videoId == videoId else { return }
                self.seek(to: self.duration)
            }
        }
    }

    private static let seekToLiveHeadScript = """
    (function() {
        const player = document.getElementById('movie_player');
        if (!player || typeof player.seekToLiveHead !== 'function') { return false; }
        player.seekToLiveHead();
        if (typeof player.playVideo === 'function') { player.playVideo(); }
        return true;
    })();
    """
}
