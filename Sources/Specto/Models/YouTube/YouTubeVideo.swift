import Foundation

// MARK: - YouTubeVideo

/// A regular YouTube video as it appears in feeds, search results, and
/// related lists.
///
/// Distinct from `Song`: YouTube's content model has no album/artist
/// metadata — videos belong to channels and carry display-ready strings
/// (view counts, relative dates) rather than structured values.
struct YouTubeVideo: Identifiable, Hashable {
    let videoId: String
    let title: String
    let channelName: String?
    let channelId: String?
    /// Display duration, e.g. "28:01". `nil` for live streams.
    let lengthText: String?
    /// Short display view count, e.g. "29K views".
    let viewCountText: String?
    /// Relative publish date, e.g. "1 year ago".
    let publishedText: String?
    let thumbnailURL: URL?
    let isLive: Bool
    /// Whether this is a YouTube Short (vertical, ≤60s).
    let isShort: Bool
    /// Percent of the video the signed-in user has already watched (0–100),
    /// when YouTube reports resume progress. `nil` when unwatched or unavailable.
    let watchedPercent: Int?
    /// "Not interested" / "Don't recommend channel" entries from the video's
    /// overflow menu. Empty when signed out or on surfaces without them.
    let feedbackActions: [YouTubeFeedbackAction]
    /// Whether only the channel's members can watch it ("Members only").
    let isMembersOnly: Bool

    var id: String {
        self.videoId
    }

    init(
        videoId: String,
        title: String,
        channelName: String? = nil,
        channelId: String? = nil,
        lengthText: String? = nil,
        viewCountText: String? = nil,
        publishedText: String? = nil,
        thumbnailURL: URL? = nil,
        isLive: Bool = false,
        isShort: Bool = false,
        watchedPercent: Int? = nil,
        feedbackActions: [YouTubeFeedbackAction] = [],
        isMembersOnly: Bool = false
    ) {
        self.videoId = videoId
        self.title = title
        self.channelName = channelName
        self.channelId = channelId
        self.lengthText = lengthText
        self.viewCountText = viewCountText
        self.publishedText = publishedText
        self.thumbnailURL = thumbnailURL
        self.isLive = isLive
        self.isShort = isShort
        self.watchedPercent = watchedPercent
        self.feedbackActions = feedbackActions
        self.isMembersOnly = isMembersOnly
    }
}

// MARK: - Link Placeholder

extension YouTubeVideo {
    /// The title a video opened from a link has until its watch page loads
    /// (ADR-0059). Here rather than in the player, which the Watch doesn't compile.
    nonisolated static var linkPlaceholderTitle: String {
        String(localized: "YouTube video")
    }
}

// MARK: - Sharing

extension YouTubeVideo {
    /// The video's page on YouTube, for sharing: Shorts open in the Shorts
    /// player there, as they do here.
    var shareURL: URL? {
        if self.isShort {
            var components = URLComponents(string: "https://www.youtube.com")
            components?.path = "/shorts/\(self.videoId)"
            return components?.url
        }
        var components = URLComponents(string: "https://www.youtube.com/watch")
        components?.queryItems = [URLQueryItem(name: "v", value: self.videoId)]
        return components?.url
    }
}
