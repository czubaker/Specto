// MARK: - YouTubeVideoWindowFullscreenPhase

/// Where the video is on its way into or out of full screen: the Mac's video window, or the
/// full screen player on iPhone and iPad.
enum YouTubeVideoWindowFullscreenPhase: Equatable {
    case windowed
    case entering
    case fullscreen
    case exiting

    var blocksWindowedControls: Bool {
        self != .windowed
    }

    var isTransitioning: Bool {
        self == .entering || self == .exiting
    }

    static func settled(isFullScreen: Bool) -> Self {
        isFullScreen ? .fullscreen : .windowed
    }
}
