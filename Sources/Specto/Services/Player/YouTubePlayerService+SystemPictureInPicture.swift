#if os(macOS)
    import Foundation
    import WebKit

    // MARK: - System Picture in Picture

    /// The system's Picture in Picture window, next to Specto's own pop-out
    /// window (ADR-0085). The page's video goes into it, from the video's
    /// right-click menu or from Specto's command; the page says when it goes in
    /// and when it comes back, and the player keeps that in
    /// ``YouTubePlayerService/isInSystemPictureInPicture``.
    extension YouTubePlayerService {
        /// Whether this Mac's WebKit has the preference that lets a page's
        /// video into the system's window. Without it the command stays grey,
        /// as the right-click item does.
        static let supportsSystemPictureInPicture = WKPreferences().responds(
            to: YouTubeWatchWebView.pictureInPicturePreferenceSetter
        )

        /// How long YouTube's page takes to pause a video coming back from
        /// the system's window, before Specto plays it again.
        static let pictureInPictureResumeDelay: Duration = .milliseconds(500)

        /// The command's name in menus.
        static func systemPictureInPictureTitle(isActive: Bool) -> String {
            isActive ? String(localized: "Exit Picture in Picture") : String(localized: "Enter Picture in Picture")
        }

        /// Whether the command can act now. Exit always can. Enter needs a
        /// video with its page loaded, not in full view, and not a short in
        /// the Shorts feed (a short plays only while it's on screen, ADR-0084).
        var canToggleSystemPictureInPicture: Bool {
            guard Self.supportsSystemPictureInPicture else { return false }
            if self.isInSystemPictureInPicture {
                return true
            }
            guard let videoId = self.currentVideo?.videoId,
                  self.surfaceLocation != .none,
                  !self.isPageUnloaded,
                  !self.isPlaybackLoading,
                  !self.isWindowFullscreen
            else { return false }
            return !ShortsFeedPlayback.shared.plays(videoId, in: self)
        }

        /// Puts the video into the system's Picture in Picture window, or
        /// takes it out. Specto's pop-out window closes first: the two never
        /// show the video at once, and the video's place while it's away is
        /// the player bar.
        func toggleSystemPictureInPicture() {
            guard self.canToggleSystemPictureInPicture,
                  let page = self.playbackController as? YouTubeWatchWebView
            else { return }
            if self.isInSystemPictureInPicture {
                page.setSystemPictureInPicture(false)
                return
            }
            if self.surfaceLocation == .floating {
                self.dockInPlayerBar()
            }
            page.setSystemPictureInPicture(true)
        }

        /// Takes the video out of the system's window without waiting for it
        /// to say so, before Specto's pop-out window takes it.
        func leaveSystemPictureInPicture() {
            guard self.isInSystemPictureInPicture else { return }
            (self.playbackController as? YouTubeWatchWebView)?.setSystemPictureInPicture(false)
            self.isInSystemPictureInPicture = false
            self.keepPlayingAfterPictureInPicture()
        }

        /// The page's video went into the system's window, or came back.
        ///
        /// Going in from Specto's pop-out window (its right-click menu) closes
        /// that window, as the command does. Coming back finds the video's
        /// page if it's still open; once the page is gone the video comes to
        /// the player bar, playing or paused as the window left it.
        func systemPictureInPictureDidChange(isActive: Bool) {
            guard self.currentVideo != nil else {
                self.isInSystemPictureInPicture = false
                return
            }
            guard isActive != self.isInSystemPictureInPicture else { return }
            DiagnosticsLogger.player.info("YouTubePlayer: system Picture in Picture \(isActive ? "began" : "ended", privacy: .public)")
            self.isInSystemPictureInPicture = isActive
            if isActive {
                if self.surfaceLocation == .floating {
                    self.dockInPlayerBar()
                }
                return
            }
            self.keepPlayingAfterPictureInPicture()
            if Self.returnsToPlayerBarAfterPictureInPicture(
                surfaceLocation: self.surfaceLocation,
                activeInlineVideoId: self.activeInlineVideoId,
                currentVideoId: self.currentVideo?.videoId
            ) {
                self.dockInPlayerBar()
            }
        }

        /// YouTube's page pauses its video as it comes back from the system's
        /// window (WebKit alone doesn't): a video that was playing there goes
        /// on playing here. One look, half a second later; a video paused in
        /// that window stays paused.
        private func keepPlayingAfterPictureInPicture() {
            guard self.isPlaying, let videoId = self.currentVideo?.videoId else { return }
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.pictureInPictureResumeDelay)
                guard let self, self.currentVideo?.videoId == videoId,
                      !self.isInSystemPictureInPicture, !self.isPlaying
                else { return }
                self.resume()
            }
        }

        /// Whether a video coming back from the system's window goes to the
        /// player bar: it was on its page, and that page has gone since.
        nonisolated static func returnsToPlayerBarAfterPictureInPicture(
            surfaceLocation: SurfaceLocation,
            activeInlineVideoId: String?,
            currentVideoId: String?
        ) -> Bool {
            surfaceLocation == .inline && currentVideoId != nil && activeInlineVideoId != currentVideoId
        }
    }
#endif
