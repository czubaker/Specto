import Foundation

// MARK: - YouTubeRoute

/// Navigation routes within the YouTube experience.
enum YouTubeRoute: Hashable {
    case watch(YouTubeVideo)
    case channel(channelId: String)
    case playlist(playlistId: String)

    /// The video of a watch page.
    var watchVideoId: String? {
        if case let .watch(video) = self {
            return video.videoId
        }
        return nil
    }
}
