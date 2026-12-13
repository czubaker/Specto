import WebKit

extension YouTubeWatchWebView {
    /// Marks every `<video>` of the page `playsinline` before it can start.
    ///
    /// An iPhone plays a video inside the page only when its element carries that attribute, and
    /// YouTube's desktop page, which the player loads, doesn't set it. Without it WebKit takes the
    /// video into the system's full screen player and pauses it there (seen in the simulator:
    /// `webkitPresentationMode` "fullscreen", paused after a second). `play()` is wrapped as well
    /// as watching for new elements, because the inline decision is made at the moment of playing.
    static let inlinePlaybackScript = """
    (function() {
        if (window.__spectoInlinePlaybackInstalled) { return; }
        window.__spectoInlinePlaybackInstalled = true;
        function mark(video) {
            try {
                if (!video.hasAttribute('playsinline')) { video.setAttribute('playsinline', ''); }
                if (!video.hasAttribute('webkit-playsinline')) { video.setAttribute('webkit-playsinline', ''); }
            } catch (e) {}
        }
        const play = HTMLMediaElement.prototype.play;
        HTMLMediaElement.prototype.play = function() {
            if (this instanceof HTMLVideoElement) { mark(this); }
            return play.apply(this, arguments);
        };
        new MutationObserver(function(records) {
            for (const record of records) {
                for (const node of record.addedNodes) {
                    if (node instanceof HTMLVideoElement) {
                        mark(node);
                    } else if (node.querySelectorAll) {
                        node.querySelectorAll('video').forEach(mark);
                    }
                }
            }
        }).observe(document.documentElement, { childList: true, subtree: true });
        document.querySelectorAll('video').forEach(mark);
    })();
    """
}

// MARK: - Whether YouTube lets the page play its video

extension YouTubeWatchWebView {
    /// What YouTube told the page about `videoId`; nil while the page has no answer about it.
    ///
    /// - Parameter matchesByPlayerData: see `YouTubePagePlayability.script`.
    func playability(of videoId: String, matchesByPlayerData: Bool) async -> YouTubePagePlayability? {
        // While another page is on its way, the one that would answer is the page being left.
        // When the same video is loaded again, that page still has YouTube's last answer about
        // it, and the new page may get a different one.
        guard let webView = self.webView,
              self.documentGeneration.pendingGeneration == nil,
              self.documentGeneration.inFlightGeneration == nil
        else { return nil }
        let answer: String? = await withCheckedContinuation { continuation in
            let script = YouTubePagePlayability.script(videoId: videoId, matchesByPlayerData: matchesByPlayerData)
            webView.evaluateJavaScript(script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
        return YouTubePagePlayability(pageAnswer: answer)
    }
}

// MARK: - What the page's video is doing

extension YouTubeWatchWebView {
    /// What the page's video is doing right now, from the page itself rather than from its
    /// last report.
    func videoState() async -> YouTubePageVideoState {
        // While another page is on its way, the one that would answer is the page being left.
        guard let webView = self.webView,
              self.documentGeneration.pendingGeneration == nil,
              self.documentGeneration.inFlightGeneration == nil
        else { return .stopped }
        let answer: String? = await withCheckedContinuation { continuation in
            webView.evaluateJavaScript(YouTubePageVideoState.script) { result, _ in
                continuation.resume(returning: result as? String)
            }
        }
        return YouTubePageVideoState(pageAnswer: answer)
    }
}

// MARK: - Changing the video inside the page

extension YouTubeWatchWebView {
    /// Whether the page is one whose player can be given another video: a watch page that
    /// finished loading, with no other on its way.
    var canChangeVideoInPage: Bool {
        self.webView != nil
            && self.currentVideoId != nil
            && self.documentGeneration.pendingGeneration == nil
            && self.documentGeneration.inFlightGeneration == nil
    }

    /// Gives the page's player another video, as YouTube's own page does when it moves on to
    /// the next one: no new document, so nothing of the page is loaded or started again, and
    /// the next song begins about as fast as the network answers.
    ///
    /// `completion` says whether the page took it. It may not (still starting, an ad it won't
    /// leave): the caller then loads the video's own page.
    func changeVideoInPage(to videoId: String, completion: @escaping (Bool) -> Void) {
        guard let webView = self.webView, self.canChangeVideoInPage,
              // What goes into the script is a video ID and nothing else.
              videoId.range(of: "^[A-Za-z0-9_-]{6,20}$", options: .regularExpression) != nil
        else {
            completion(false)
            return
        }
        self.pendingSeek = nil
        self.currentVideoId = videoId
        let script = """
        (function() {
            const player = document.getElementById('movie_player');
            if (!player || typeof player.loadVideoById !== 'function' || typeof player.getVideoData !== 'function') {
                return false;
            }
            const data = player.getVideoData();
            if (!data || !data.video_id) { return false; }
            player.loadVideoById({ videoId: '\(videoId)' });
            return true;
        })();
        """
        webView.evaluateJavaScript(script) { result, _ in
            completion((result as? Bool) == true)
        }
    }

    /// Stops the page's video where it is, without the player service hearing of a pause: the
    /// video is being replaced, and what replaces it must start by itself.
    func silenceVideoBeingReplaced() {
        self.webView?.evaluateJavaScript(
            "document.querySelectorAll('video').forEach(function(video) { try { video.pause(); } catch (e) {} });",
            completionHandler: nil
        )
    }
}

extension YouTubeWatchWebView {
    /// Raises the page's captions to `fraction` of the video's height from its lower edge, clear
    /// of what Specto draws there (the Shorts feed's caption), or puts them back where a video's
    /// page has them (`nil`). The page's style sheet reads the place from a variable; a page
    /// loaded anew starts at the usual place.
    func liftCaptions(_ fraction: Double?) {
        let script = if let fraction {
            "document.documentElement.style.setProperty('--specto-caption-bottom', '\(Int((fraction * 100).rounded()))%');"
        } else {
            "document.documentElement.style.removeProperty('--specto-caption-bottom');"
        }
        self.webView?.evaluateJavaScript(script, completionHandler: nil)
    }
}
