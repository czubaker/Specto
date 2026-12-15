import SwiftUI

// MARK: - VideoPlayerView

/// The video with everything drawn over it: the picture, the still shown until it starts, and
/// Specto's controls (`PlayerOverlay`). The watch page and the full screen player both show this.
///
/// The controls are the same over either player. Over YouTube's web player they step aside in
/// two cases, and the page takes the touches itself: while YouTube waits for an answer about
/// cookies, and while it plays an ad of its own (so its Skip button can be pressed).
struct VideoPlayerView: View {
    @Environment(YouTubePlayerService.self) private var player

    /// The page's video. Nil in full screen, which shows whatever is playing.
    let video: YouTubeVideo?
    let isFullScreen: Bool
    var onBack: (() -> Void)?

    /// The page this video is on, when it is on one: put away, the video shrinks into the
    /// mini player, and on that way it is the picture alone.
    @Environment(WatchPageDrag.self) private var pageDrag: WatchPageDrag?

    @State private var controller = MobilePlaybackController.shared
    @State private var cookieChoice = CookieChoice.shared

    var body: some View {
        ZStack {
            Color.black
            YouTubeWatchSurfaceView(
                expectedVideoId: self.video?.videoId,
                location: self.isFullScreen ? self.player.surfaceLocation : .inline,
                isFullScreenHost: self.isFullScreen
            )
            .allowsHitTesting(self.pageTakesTouches)
            self.overlays
        }
        .animation(.easeOut(duration: 0.25), value: self.player.isPlaybackLoading)
        .task(id: self.controller.isWebPictureInPictureActive) {
            // The floating window has its own close button; notice when it was used.
            while self.controller.isWebPictureInPictureActive, !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                self.controller.refreshWebPictureInPictureState()
            }
        }
    }

    private var isOnItsWay: Bool {
        !self.isFullScreen && self.pageDrag?.isMoving == true
    }

    /// What is drawn over the picture: the still until it starts, and over that the spinner, the
    /// notices and Specto's controls, which a video on its way to the mini player goes without.
    private var overlays: some View {
        ZStack {
            if !self.isCurrent || self.player.isPlaybackLoading || self.refusal != nil,
               !self.isWaitingForCookieAnswer, !self.isShowingPageAd
            {
                self.poster
                    .transition(.opacity)
            }
            self.controls
                .opacity(self.isOnItsWay ? 0 : 1)
                // Gone at once, also when the way is an animation (the Minimize button); back
                // softly once the video is in its place.
                .animation(self.isOnItsWay ? nil : .easeOut(duration: 0.2), value: self.isOnItsWay)
        }
    }

    @ViewBuilder
    private var controls: some View {
        if !self.isCurrent {
            ProgressView()
                .controlSize(.large)
                .tint(.white)
            // The way out while the video hasn't started, or never does.
            // With the iPad's player bar under the page, the bar's picture is the way out.
            if let onBack = self.onBack, !self.isFullScreen, !self.controlsOnBar {
                MinimizeButton(action: onBack)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .padding(.horizontal, 4)
            }
        } else if self.isWaitingForCookieAnswer {
            CookieQuestionNotice()
        } else if let refusal = self.refusal {
            RefusedVideoNotice(reason: refusal.reason, onBack: self.isFullScreen ? nil : self.onBack)
                .transition(.opacity)
        } else if self.isShowingPageAd {
            AdBadge(onBack: self.isFullScreen ? nil : self.onBack)
        } else {
            if self.controller.isPictureInPictureActive {
                PictureInPictureNote()
            }
            PlayerOverlay(isFullScreen: self.isFullScreen, onBack: self.onBack, controlsOnBar: self.controlsOnBar)
        }
    }

    private var isWeb: Bool {
        self.controller.engine == .web
    }

    /// On a wide iPad the video's page has the Mac's player bar at its foot, with the video's
    /// controls (`iPadPlayerBar(isShown:onWatchPage:)`); full screen has none.
    private var controlsOnBar: Bool {
        !self.isFullScreen && self.pageDrag != nil && PlayerBarPlace.shared.hasPlayerBar
            && self.player.showsMainWindowPlayerBar
    }

    private var isWaitingForCookieAnswer: Bool {
        self.isWeb && self.cookieChoice.isWaiting && !self.cookieChoice.isShowingQuestion
    }

    private var isShowingPageAd: Bool {
        self.isWeb && self.player.isShowingAd
    }

    /// YouTube's refusal of this video, when it gave one.
    private var refusal: MobilePlaybackController.Refusal? {
        guard self.isWeb, self.isCurrent, let refusal = self.controller.refusal,
              refusal.videoId == self.player.currentVideo?.videoId,
              // A video that plays after all (a premiere that began) was not refused.
              !self.player.isPlaying
        else { return nil }
        return refusal
    }

    private var pageTakesTouches: Bool {
        self.isWeb && self.isCurrent && (self.isShowingPageAd || self.cookieChoice.isShowingQuestion)
    }

    /// Whether the player is on this page's video (and not on one a newer page started).
    private var isCurrent: Bool {
        guard let video = self.video else { return self.player.currentVideo != nil }
        return self.player.currentVideo?.videoId == video.videoId
    }

    /// The video's thumbnail, until the first frame is there.
    @ViewBuilder
    private var poster: some View {
        if let url = (self.video ?? self.player.currentVideo)?.thumbnailURL {
            RemoteImage(url: url)
                .allowsHitTesting(false)
        }
    }
}

// MARK: - AdBadge

/// While YouTube's web player shows an ad of its own: a mark that says so, and the way out of
/// the page. Everything else is the page's, so its Skip button works.
struct AdBadge: View {
    var onBack: (() -> Void)?

    @State private var offer = AdBlockingOffer.shared

    var body: some View {
        HStack(spacing: 10) {
            if let onBack = self.onBack {
                MinimizeButton(action: onBack)
            }
            Text(String(localized: "Ad"))
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(.black)
                .background(.yellow, in: .rect(cornerRadius: 4))
            // The moment someone wants the ad blocker is while an ad plays.
            if !self.offer.isBlocking {
                Button(String(localized: "Block Ads")) {
                    self.offer.isPresented = true
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.glass)
                .controlSize(.small)
            }
        }
        .padding(.horizontal, self.onBack == nil ? 12 : 4)
        .padding(.top, self.onBack == nil ? 8 : 0)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

// MARK: - MinimizeButton

/// The arrow in the video's corner that puts its page away.
private struct MinimizeButton: View {
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            Image(systemName: "chevron.down")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(radius: 3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Minimize"))
    }
}

// MARK: - PictureInPictureNote

/// Where the video was, while it floats in Picture in Picture.
private struct PictureInPictureNote: View {
    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "pip")
                .font(.largeTitle)
            Text(String(localized: "Picture in Picture"))
                .font(.subheadline.weight(.medium))
        }
        .foregroundStyle(.white.opacity(0.8))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black)
        .allowsHitTesting(false)
    }
}

// MARK: - RefusedVideoNotice

/// Over the video's still when YouTube told the page it won't play the video: that it won't,
/// YouTube's own reason, and a way to ask again (the reason may be gone by then: the viewer
/// joined the channel, the premiere began).
struct RefusedVideoNotice: View {
    let reason: String?
    var onBack: (() -> Void)?

    @Environment(YouTubePlayerService.self) private var player

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: "play.slash.fill")
                .font(.title2)
                .accessibilityHidden(true)
            Text(String(localized: "YouTube won't play this video."))
                .font(.subheadline.weight(.semibold))
            if let reason = self.reason {
                Text(verbatim: reason)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(4)
                    .minimumScaleFactor(0.85)
            }
            Button(String(localized: "Try Again")) {
                self.player.resume()
            }
            .font(.footnote.weight(.semibold))
            .buttonStyle(.glass)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(.white)
        .padding(.horizontal, 24)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.72))
        .overlay(alignment: .topLeading) {
            if let onBack = self.onBack {
                MinimizeButton(action: onBack)
                    .padding(.horizontal, 4)
            }
        }
    }
}

// MARK: - CookieQuestionNotice

/// Over the paused video while YouTube waits for an answer to its cookie question.
struct CookieQuestionNotice: View {
    @Environment(YouTubePlayerService.self) private var player

    var body: some View {
        VStack(spacing: 10) {
            Text(String(localized: "YouTube is waiting for your answer about cookies."))
                .font(.subheadline.weight(.medium))
                .multilineTextAlignment(.center)
                .foregroundStyle(.white)
            Button(String(localized: "Show YouTube's Question")) {
                CookieChoice.shared.showQuestion(player: self.player)
            }
            .buttonStyle(.glassProminent)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.black.opacity(0.7))
    }
}
