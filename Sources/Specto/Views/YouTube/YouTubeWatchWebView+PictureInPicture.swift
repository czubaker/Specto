#if os(macOS)
    import WebKit

    // MARK: - System Picture in Picture

    extension YouTubeWatchWebView {
        /// WebKit's preference that lets a page's video go into the system's
        /// Picture in Picture window, the one Safari turns on. macOS has no
        /// public switch for it (`allowsPictureInPictureMediaPlayback` is
        /// iOS-only) and leaves it off, so the video's right-click item is
        /// grey. A macOS whose WebKit lacks the setter keeps it grey (ADR-0085).
        static let pictureInPicturePreferenceSetter = NSSelectorFromString(
            "_setAllowsPictureInPictureMediaPlayback:"
        )

        /// The bridge message the page sends when its video goes into the
        /// system's window or comes back.
        static let pictureInPictureMessageType = "PICTURE_IN_PICTURE"

        static func allowSystemPictureInPicture(in configuration: WKWebViewConfiguration) {
            let preferences = configuration.preferences
            let setter = Self.pictureInPicturePreferenceSetter
            guard preferences.responds(to: setter),
                  let method = class_getInstanceMethod(type(of: preferences), setter)
            else { return }
            typealias SetBool = @convention(c) (AnyObject, Selector, Bool) -> Void
            let set = unsafeBitCast(method_getImplementation(method), to: SetBool.self)
            set(preferences, setter, true)
        }

        /// Tells Specto when the page's video goes into the system's window
        /// and when it comes back. Three listeners on the document, which run
        /// only when the video's presentation changes: nothing runs while no
        /// Picture in Picture is in use.
        static var pictureInPictureObserverScript: String {
            """
            (function() {
                'use strict';
                if (window.__spectoObservesPictureInPicture) { return; }
                window.__spectoObservesPictureInPicture = true;
                let reported = false;
                function report(isActive) {
                    if (isActive === reported) { return; }
                    reported = isActive;
                    const bridge = window.webkit && window.webkit.messageHandlers.youtubePlayer;
                    if (!bridge) { return; }
                    bridge.postMessage({
                        type: '\(Self.pictureInPictureMessageType)',
                        isActive: isActive,
                        documentGeneration: window.__spectoDocumentGeneration
                    });
                }
                document.addEventListener('enterpictureinpicture', function() { report(true); }, true);
                document.addEventListener('leavepictureinpicture', function() { report(false); }, true);
                document.addEventListener('webkitpresentationmodechanged', function(event) {
                    const video = event.target;
                    if (!video || typeof video.webkitPresentationMode !== 'string') { return; }
                    report(video.webkitPresentationMode === 'picture-in-picture');
                }, true);
            })();
            """
        }

        /// Puts the page's video into the system's window, or takes it out,
        /// through the page's Picture-in-Picture API. WebKit runs a script it
        /// is asked to call as a user gesture, which entering asks for.
        /// (`webkitSetPresentationMode` is no way in: on YouTube it marks the
        /// video as away without opening the window, and won't take it back.)
        func setSystemPictureInPicture(_ isActive: Bool) {
            guard let webView = self.webView else { return }
            webView.callAsyncJavaScript(
                Self.pictureInPictureScript,
                arguments: ["isActive": isActive],
                in: nil,
                in: .page
            ) { result in
                let outcome = switch result {
                case let .success(value): (value as? String) ?? "none"
                case let .failure(error): String(describing: error)
                }
                DiagnosticsLogger.player.info(
                    "YouTubePlayer: system Picture in Picture \(isActive ? "enter" : "exit", privacy: .public): \(outcome, privacy: .public)"
                )
            }
        }

        static let pictureInPictureScript = """
        const video = document.querySelector('#movie_player video') || document.querySelector('video');
        if (!video) { return 'no video'; }
        if (isActive) {
            if (document.pictureInPictureElement === video) { return 'already in'; }
            try {
                await video.requestPictureInPicture();
                return 'entered';
            } catch (error) {
                return 'refused: ' + error.name + ': ' + error.message
                    + ' (disablePictureInPicture ' + video.disablePictureInPicture + ')';
            }
        }
        if (!document.pictureInPictureElement) { return 'not in'; }
        try {
            await document.exitPictureInPicture();
            return 'exited';
        } catch (error) {
            return 'refused: ' + error.name + ': ' + error.message;
        }
        """
    }
#endif
