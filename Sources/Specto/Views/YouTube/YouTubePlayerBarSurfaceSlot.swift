import SwiftUI

// MARK: - YouTubePlayerBarSurfaceSlot

/// The fixed slot at the YouTube player bar's leading end (ADR-0073): the
/// video itself while it's shrunk into the bar, otherwise the current
/// video's thumbnail. It isn't one of the bar's customizable items, and the
/// Thumbnail item steps aside while it shows.
///
/// A click takes the video back to its watch page, and that's all it does:
/// nothing shows over the video on hover. Pop Out and Close Video are player
/// bar items of their own (Picture in Picture, Close Video), and VoiceOver
/// offers them here as actions.
struct YouTubePlayerBarSurfaceSlot: View {
    /// What the slot shows.
    enum Content: Equatable {
        /// The live watch surface, shrunk into the bar.
        case video
        /// The current video's thumbnail.
        case thumbnail
    }

    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let content = Self.content(
            for: self.youtubePlayer.surfaceLocation,
            isPageUnloaded: self.youtubePlayer.isPageUnloaded
        )
        let canReturn = Self.canReturnToWatchPage(from: self.youtubePlayer.surfaceLocation)
        let isInPictureInPicture = self.isInSystemPictureInPicture
        ZStack {
            switch content {
            case .video:
                #if os(iOS)
                    // At its page's size, shrunk, as the iPhone's mini player shows it.
                    PlayerBarSlotPicture()
                        .allowsHitTesting(false)
                        .transition(.opacity)
                #else
                    YouTubeWatchSurfaceView(location: .playerBar)
                        // Clicks belong to the slot, not to YouTube's player.
                        .allowsHitTesting(false)
                        .transition(.opacity)
                #endif
            case .thumbnail:
                self.thumbnail
                    .transition(.opacity)
            }
            if isInPictureInPicture {
                Self.pictureInPicturePlaceholder
                    .transition(.opacity)
            }
        }
        .frame(width: YouTubePlayerBarMetrics.surfaceSlotWidth, height: YouTubePlayerBarMetrics.surfaceSlotHeight)
        .background(.black)
        .clipShape(Self.shape)
        .overlay {
            #if os(macOS)
                if isInPictureInPicture {
                    self.exitPictureInPictureButton
                } else if canReturn {
                    self.returnButton(content: content)
                }
            #else
                if canReturn {
                    self.returnButton(content: content)
                }
            #endif
        }
        .overlay {
            Self.shape
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .contentShape(Self.shape)
        .animation(self.reduceMotion ? nil : AppAnimation.quick, value: content)
        .animation(self.reduceMotion ? nil : AppAnimation.quick, value: isInPictureInPicture)
        .help(Self.help(canReturn: canReturn, isInPictureInPicture: isInPictureInPicture))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Video in Player Bar"))
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.playerBarSurfaceSlot)
        #if os(macOS)
            .tourAnchor(.playerBarVideo, arrowEdge: .top)
        #else
            // Where the iPad's video page lands its video when it is put away.
            .background { MiniPlayerPictureMark() }
        #endif
    }

    /// Concentric with the capsule's rounded end.
    static var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(
            topLeadingRadius: YouTubePlayerBarMetrics.surfaceSlotLeadingRadius,
            bottomLeadingRadius: YouTubePlayerBarMetrics.surfaceSlotLeadingRadius,
            bottomTrailingRadius: YouTubePlayerBarMetrics.surfaceSlotTrailingRadius,
            topTrailingRadius: YouTubePlayerBarMetrics.surfaceSlotTrailingRadius,
            style: .continuous
        )
    }

    /// The slot's shape as a path for AppKit's layer mask. SwiftUI mirrors
    /// the shape in a right-to-left layout, where the slot sits at the
    /// capsule's right end; `Shape.path(in:)` always puts the leading corners
    /// on the left, so the mask mirrors it to match.
    static func maskPath(in bounds: CGRect, layoutDirection: LayoutDirection) -> CGPath {
        let path = self.shape.path(in: bounds).cgPath
        guard layoutDirection == .rightToLeft else { return path }
        var mirror = CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: bounds.minX + bounds.maxX, ty: 0)
        return path.copy(using: &mirror) ?? path
    }

    private var isInSystemPictureInPicture: Bool {
        self.youtubePlayer.isInSystemPictureInPicture
    }

    private static func help(canReturn: Bool, isInPictureInPicture: Bool) -> String {
        if isInPictureInPicture {
            return String(localized: "Playing in Picture in Picture")
        }
        return canReturn ? String(localized: "Return to Video") : String()
    }

    // MARK: - Picture in Picture

    /// What the slot shows while the video plays in the system's Picture in
    /// Picture window, as a video element in Safari does (ADR-0085).
    private static var pictureInPicturePlaceholder: some View {
        Rectangle()
            .fill(.black)
            .overlay {
                Image(systemName: "pip")
                    .font(.system(size: 15))
                    .foregroundStyle(.white.opacity(0.7))
            }
            .accessibilityHidden(true)
    }

    #if os(macOS)
        /// The whole slot, clear: a click brings the video back from the
        /// system's window.
        private var exitPictureInPictureButton: some View {
            Button {
                self.youtubePlayer.toggleSystemPictureInPicture()
            } label: {
                Color.clear
                    .contentShape(Self.shape)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Exit Picture in Picture"))
            .accessibilityValue(String(localized: "Playing in Picture in Picture"))
            .accessibilityActions {
                Button(String(localized: "Close Video"), action: self.close)
            }
        }
    #endif

    // MARK: - Thumbnail

    private var thumbnail: some View {
        CachedAsyncImage(
            url: self.thumbnailURL,
            targetSize: CGSize(
                width: YouTubePlayerBarMetrics.surfaceSlotWidth * 2,
                height: YouTubePlayerBarMetrics.surfaceSlotHeight * 2
            )
        ) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "play.rectangle")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                }
        }
        .frame(width: YouTubePlayerBarMetrics.surfaceSlotWidth, height: YouTubePlayerBarMetrics.surfaceSlotHeight)
        .clipped()
    }

    private var thumbnailURL: URL? {
        guard let video = self.youtubePlayer.currentVideo else { return nil }
        return video.thumbnailURL ?? URL(string: "https://i.ytimg.com/vi/\(video.videoId)/mqdefault.jpg")
    }

    // MARK: - Click

    /// The whole slot, clear: a click takes the video back to its watch page.
    private func returnButton(content: Content) -> some View {
        Button(action: self.returnToWatchPage) {
            Color.clear
                .contentShape(Self.shape)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Return to Video"))
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.playerBarSurfaceReturn)
        .accessibilityActions {
            #if os(macOS)
                // The iPad has no video window: its mini player is only for a narrow window.
                if content == .video {
                    Button(String(localized: "Pop Out to a Window"), action: self.popOut)
                        .disabled(self.youtubePlayer.isWindowFullscreen)
                }
            #endif
            Button(String(localized: "Close Video"), action: self.close)
        }
    }

    private func returnToWatchPage() {
        self.youtubePlayer.returnToWatchPage()
    }

    #if os(macOS)
        private func popOut() {
            guard !self.youtubePlayer.isWindowFullscreen else { return }
            self.youtubePlayer.popOutToWindow()
        }
    #endif

    private func close() {
        self.youtubePlayer.stop()
    }
}

// MARK: - Policy

extension YouTubePlayerBarSurfaceSlot {
    /// Whether the bar starts with the slot: in the main window, while a
    /// video is current, and either shrunk into the bar or with Settings
    /// shrinking videos into it. The pop-out window's bar has the video above
    /// it, and the other choices leave the bar as it was.
    static func isShown(
        isDetachedWindow: Bool,
        hasCurrentVideo: Bool,
        surfaceLocation: YouTubePlayerService.SurfaceLocation,
        leaveBehavior: YouTubeLeaveVideoBehavior,
        isInSystemPictureInPicture: Bool = false
    ) -> Bool {
        guard !isDetachedWindow, hasCurrentVideo else { return false }
        // The video plays in the system's window: the slot says so, whatever
        // leaving a video does.
        return surfaceLocation == .playerBar || leaveBehavior == .shrinkIntoPlayerBar
            || isInSystemPictureInPicture
    }

    /// - Parameter isPageUnloaded: The paused video's page was freed while
    ///   music played (ADR-0074): its thumbnail stands in until it's played
    ///   or its watch page is opened.
    static func content(
        for surfaceLocation: YouTubePlayerService.SurfaceLocation,
        isPageUnloaded: Bool = false
    ) -> Content {
        surfaceLocation == .playerBar && !isPageUnloaded ? .video : .thumbnail
    }

    /// Whether a click can take the video back to its watch page: from the
    /// bar, or from the pop-out window while it sits in the Dock. On the
    /// watch page itself there's nowhere to go.
    static func canReturnToWatchPage(from surfaceLocation: YouTubePlayerService.SurfaceLocation) -> Bool {
        surfaceLocation == .playerBar || surfaceLocation == .floating
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let playerBarSurfaceSlot = "youtubeContent.playerBarSurfaceSlot"
    static let playerBarSurfaceReturn = "youtubeContent.playerBarSurfaceReturn"
    static let playerBarCloseVideo = "youtubeContent.playerBarCloseVideo"
}
