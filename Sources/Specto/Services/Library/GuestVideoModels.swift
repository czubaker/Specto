import Foundation

// MARK: - GuestVideo

/// A YouTube video as the Guest stores it (ADR-0069).
///
/// `YouTubeVideo` isn't `Codable`, and some of its fields don't belong on disk:
/// view counts and "1 year ago" go stale, and resume progress and feedback
/// actions are account state. This keeps what a row needs to draw.
struct GuestVideo: Codable, Equatable, Identifiable {
    let videoId: String
    var title: String
    var channelName: String?
    var channelId: String?
    var lengthText: String?
    var thumbnailURL: URL?
    var isLive: Bool
    var isShort: Bool

    var id: String {
        self.videoId
    }

    init(_ video: YouTubeVideo) {
        self.videoId = video.videoId
        // A link opens with a stand-in title until its watch page loads; that
        // is stored as a placeholder, so it gets the real title later.
        let isStandIn = video.title.isEmpty || video.title == YouTubePlayerService.linkPlaceholderTitle
        self.title = isStandIn ? video.videoId : video.title
        self.channelName = video.channelName
        self.channelId = video.channelId
        self.lengthText = video.lengthText
        self.thumbnailURL = video.thumbnailURL
        self.isLive = video.isLive
        self.isShort = video.isShort
    }

    /// The video as the screens expect it, with the Guest's own progress.
    func video(watchedPercent: Int? = nil) -> YouTubeVideo {
        YouTubeVideo(
            videoId: self.videoId,
            title: self.title,
            channelName: self.channelName,
            channelId: self.channelId,
            lengthText: self.lengthText,
            thumbnailURL: self.thumbnailURL,
            isLive: self.isLive,
            isShort: self.isShort,
            watchedPercent: watchedPercent
        )
    }

    /// A placeholder until the real title arrives, so an ID alone still shows a row.
    static func placeholder(videoId: String) -> GuestVideo {
        GuestVideo(YouTubeVideo(videoId: videoId, title: videoId))
    }

    var isPlaceholder: Bool {
        self.title == self.videoId && self.channelName == nil
    }
}

// MARK: - GuestVideoEntry

/// A video in a Guest list: liked videos or Watch Later, newest first.
struct GuestVideoEntry: Codable, Equatable {
    var video: GuestVideo
    let addedAt: Date
}

// MARK: - GuestChannel

/// A channel the Guest subscribed to.
struct GuestChannel: Codable, Equatable, Identifiable {
    let channelId: String
    var name: String
    var handle: String?
    var thumbnailURL: URL?
    let subscribedAt: Date

    var id: String {
        self.channelId
    }

    init(_ channel: YouTubeChannel, subscribedAt: Date) {
        self.channelId = channel.channelId
        self.name = channel.name
        self.handle = channel.handle
        self.thumbnailURL = channel.thumbnailURL
        self.subscribedAt = subscribedAt
    }

    var channel: YouTubeChannel {
        YouTubeChannel(channelId: self.channelId, name: self.name, handle: self.handle, thumbnailURL: self.thumbnailURL)
    }
}

// MARK: - GuestVideoPlaylist

/// A YouTube playlist that exists only on this Mac.
struct GuestVideoPlaylist: Codable, Equatable, Identifiable {
    struct Entry: Codable, Equatable, Identifiable {
        let id: String
        var video: GuestVideo
        let addedAt: Date
    }

    let id: String
    var title: String
    let createdAt: Date
    var updatedAt: Date
    var entries: [Entry]
}

// MARK: - GuestSavedVideoPlaylist

/// Someone else's YouTube playlist the Guest saved.
struct GuestSavedVideoPlaylist: Codable, Equatable, Identifiable {
    let playlistId: String
    var title: String
    var channelName: String?
    var videoCountText: String?
    var thumbnailURL: URL?
    var firstVideoId: String?
    let savedAt: Date

    var id: String {
        self.playlistId
    }

    init(_ playlist: YouTubePlaylist, savedAt: Date) {
        self.playlistId = playlist.playlistId
        self.title = playlist.title
        self.channelName = playlist.channelName
        self.videoCountText = playlist.videoCountText
        self.thumbnailURL = playlist.thumbnailURL
        self.firstVideoId = playlist.firstVideoId
        self.savedAt = savedAt
    }

    var playlist: YouTubePlaylist {
        YouTubePlaylist(
            playlistId: self.playlistId,
            title: self.title,
            channelName: self.channelName,
            videoCountText: self.videoCountText,
            thumbnailURL: self.thumbnailURL,
            firstVideoId: self.firstVideoId
        )
    }
}

// MARK: - GuestWatchEntry

/// A video the Guest watched, with where it stopped, so History shows the
/// progress bar and playback can resume there.
struct GuestWatchEntry: Codable, Equatable, Identifiable {
    let id: String
    var video: GuestVideo
    var watchedAt: Date
    /// Seconds into the video when it was last left.
    var position: Double
    /// The video's length in seconds, when known.
    var duration: Double?

    /// 0–100, as `YouTubeVideo.watchedPercent` expects; nil when unknown.
    var watchedPercent: Int? {
        guard let duration, duration > 0 else { return nil }
        return min(100, max(0, Int((self.position / duration * 100).rounded())))
    }
}

// MARK: - GuestHintCache

/// What the app showed recently, by ID, so a mutation that only carries an ID
/// can still store a title and artwork. Oldest entries go past `limit`.
struct GuestHintCache<Value> {
    private var values: [String: Value] = [:]
    private var order: [String] = []
    let limit: Int

    init(limit: Int) {
        self.limit = limit
    }

    subscript(id: String) -> Value? {
        self.values[id]
    }

    mutating func remember(_ value: Value, id: String) {
        if self.values[id] == nil {
            self.order.append(id)
            if self.order.count > self.limit {
                let dropped = self.order.removeFirst()
                self.values.removeValue(forKey: dropped)
            }
        }
        self.values[id] = value
    }
}
