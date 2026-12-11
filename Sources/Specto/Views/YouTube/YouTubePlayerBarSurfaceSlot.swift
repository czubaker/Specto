import SwiftUI

// MARK: - YouTubePlayerBarSurfaceSlot

/// The fixed slot at the YouTube player bar's leading end (ADR-0073): the
/// video itself while it's shrunk into the bar, otherwise the current
/// video's thumbnail. It isn't one of the bar's customizable items, and the
/// Thumbnail item steps aside while it shows.
///
/// A click takes the video back to its watch page. Hovering over the video
/// offers that, Pop Out to a Window, and Close Video.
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
    @Environment(\.accessibilityVoiceOverEnabled) private var isVoiceOverEnabled

    @State private var isHovering: Bool

    /// - Parameter isHovering: starts with the pointer over the slot, so a
    ///   preview or a render can show the controls.
    init(isHovering: Bool = false) {
        self._isHovering = State(initialValue: isHovering)
    }

    var body: some View {
        let content = Self.content(
            for: self.youtubePlayer.surfaceLocation,
            isPageUnloaded: self.youtubePlayer.isPageUnloaded
        )
        let canReturn = Self.canReturnToWatchPage(from: self.youtubePlayer.surfaceLocation)
        ZStack {
            switch content {
            case .video:
                YouTubeWatchSurfaceView(location: .playerBar)
                    // Clicks belong to the slot, not to YouTube's player.
                    .allowsHitTesting(false)
                    .transition(.opacity)
            case .thumbnail:
                self.thumbnail
                    .transition(.opacity)
            }
        }
        .frame(width: YouTubePlayerBarMetrics.surfaceSlotWidth, height: YouTubePlayerBarMetrics.surfaceSlotHeight)
        .background(.black)
        .clipShape(Self.shape)
        .overlay {
            self.overlay(content: content, canReturn: canReturn)
        }
        .overlay {
            Self.shape
                .strokeBorder(.white.opacity(0.12), lineWidth: 0.5)
                .allowsHitTesting(false)
        }
        .contentShape(Self.shape)
        .onHover { hovering in
            self.isHovering = hovering
        }
        .animation(self.reduceMotion ? nil : AppAnimation.quick, value: content)
        .animation(self.reduceMotion ? nil : AppAnimation.quick, value: self.isHovering)
        .help(canReturn ? String(localized: "Return to Video") : String())
        .accessibilityElement(children: .contain)
        .accessibilityLabel(String(localized: "Video in Player Bar"))
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.playerBarSurfaceSlot)
        .tourAnchor(.playerBarVideo, arrowEdge: .top)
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

    // MARK: - Controls

    @ViewBuilder
    private func overlay(content: Content, canReturn: Bool) -> some View {
        let showsControls = content == .video && (self.isHovering || self.isVoiceOverEnabled)
        ZStack {
            // The whole slot takes the video back; the buttons sit above it.
            if canReturn {
                Button(action: self.returnToWatchPage) {
                    Color.black.opacity(showsControls || self.isHovering ? 0.38 : 0.001)
                        .overlay {
                            if !showsControls, self.isHovering {
                                Image(systemName: "arrow.up.left.and.arrow.down.right")
                                    .font(.system(size: 12, weight: .semibold))
                                    .foregroundStyle(.white)
                            }
                        }
                        .contentShape(Self.shape)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Return to Video"))
                .accessibilityIdentifier(AccessibilityID.YouTubeContent.playerBarSurfaceReturn)
            }

            if showsControls {
                HStack(spacing: 3) {
                    SlotControlButton(
                        systemImage: "arrow.up.left.and.arrow.down.right",
                        label: String(localized: "Return to Video"),
                        accessibilityID: AccessibilityID.YouTubeContent.playerBarSurfaceReturnButton,
                        action: self.returnToWatchPage
                    )
                    SlotControlButton(
                        systemImage: "pip.enter",
                        label: String(localized: "Pop Out to a Window"),
                        accessibilityID: AccessibilityID.YouTubeContent.playerBarSurfacePopOut,
                        action: self.popOut
                    )
                    .disabled(self.youtubePlayer.isWindowFullscreen)
                    SlotControlButton(
                        systemImage: "xmark",
                        label: String(localized: "Close Video"),
                        accessibilityID: AccessibilityID.YouTubeContent.playerBarSurfaceClose,
                        action: self.close
                    )
                }
                .transition(.opacity)
            }
        }
        // Over the video, in either appearance.
        .environment(\.colorScheme, .dark)
    }

    private func returnToWatchPage() {
        HapticService.toggle()
        self.youtubePlayer.returnToWatchPage()
    }

    private func popOut() {
        guard !self.youtubePlayer.isWindowFullscreen else { return }
        HapticService.toggle()
        self.youtubePlayer.popOutToWindow()
    }

    private func close() {
        HapticService.toggle()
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
        leaveBehavior: YouTubeLeaveVideoBehavior
    ) -> Bool {
        guard !isDetachedWindow, hasCurrentVideo else { return false }
        return surfaceLocation == .playerBar || leaveBehavior == .shrinkIntoPlayerBar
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

// MARK: - SlotControlButton

/// A small round button over the shrunk video.
private struct SlotControlButton: View {
    let systemImage: String
    let label: String
    let accessibilityID: String
    let action: () -> Void

    @Environment(\.isEnabled) private var isEnabled
    @State private var isHovering = false

    var body: some View {
        Button(action: self.action) {
            Image(systemName: self.systemImage)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.white.opacity(self.isEnabled ? 1 : 0.4))
                .frame(width: 19, height: 19)
                .background {
                    Circle()
                        .fill(.black.opacity(self.isHovering ? 0.75 : 0.5))
                }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .onHover { hovering in
            self.isHovering = hovering
        }
        .help(self.label)
        .accessibilityLabel(self.label)
        .accessibilityIdentifier(self.accessibilityID)
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let playerBarSurfaceSlot = "youtubeContent.playerBarSurfaceSlot"
    static let playerBarSurfaceReturn = "youtubeContent.playerBarSurfaceReturn"
    static let playerBarSurfaceReturnButton = "youtubeContent.playerBarSurfaceReturnButton"
    static let playerBarSurfacePopOut = "youtubeContent.playerBarSurfacePopOut"
    static let playerBarSurfaceClose = "youtubeContent.playerBarSurfaceClose"
}
