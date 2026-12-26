import CoreTransferable
import Foundation

// MARK: - Song

/// Represents a song/track from YouTube Music.
struct Song: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let artists: [Artist]
    let album: Album?
    var duration: TimeInterval?
    let thumbnailURL: URL?
    let videoId: String
    let isPlayable: Bool

    /// Whether this track has a music video available.
    var hasVideo: Bool?

    /// The type of music video (OMV, ATV, UGC, etc.).
    /// Use `musicVideoType?.hasVideoContent` to check if video is worth displaying.
    var musicVideoType: MusicVideoType?

    /// Like/dislike status of the song (nil if unknown).
    var likeStatus: LikeStatus?

    /// Whether the song is in the user's library (nil if unknown).
    var isInLibrary: Bool?

    /// Feedback tokens for library add/remove operations.
    var feedbackTokens: FeedbackTokens?

    /// Whether this song carries an explicit-content badge (nil if unknown).
    var isExplicit: Bool?

    /// This track's occurrence-specific identifier within a playlist, required to remove
    /// the correct instance (the same song can appear more than once in a playlist).
    /// Only populated when the song was parsed from a playlist's track list.
    var playlistSetVideoId: String?

    /// Video ID of this track's audio recording, when the row itself is a music video.
    ///
    /// Album rows are sometimes official music videos (`MUSIC_VIDEO_TYPE_OMV`). YouTube
    /// Music still advertises the audio recording of the same track in the row's
    /// credits menu, and this carries that ID. `nil` when the row is already an audio
    /// recording or when no credits entry was present — use `preferredAudioVideoId`
    /// to resolve either case.
    var audioTrackVideoId: String?

    /// The audio recording to prefer for this track, falling back to `videoId`.
    var preferredAudioVideoId: String {
        self.audioTrackVideoId ?? self.videoId
    }

    private enum CodingKeys: String, CodingKey {
        case id
        case title
        case artists
        case album
        case duration
        case thumbnailURL
        case videoId
        case isPlayable
        case hasVideo
        case musicVideoType
        case likeStatus
        case isInLibrary
        case feedbackTokens
        case isExplicit
        case playlistSetVideoId
        case audioTrackVideoId
    }

    /// Memberwise initializer with default values for mutable properties.
    init(
        id: String,
        title: String,
        artists: [Artist],
        album: Album? = nil,
        duration: TimeInterval? = nil,
        thumbnailURL: URL? = nil,
        videoId: String,
        isPlayable: Bool = true,
        hasVideo: Bool? = nil,
        musicVideoType: MusicVideoType? = nil,
        likeStatus: LikeStatus? = nil,
        isInLibrary: Bool? = nil,
        feedbackTokens: FeedbackTokens? = nil,
        isExplicit: Bool? = nil,
        playlistSetVideoId: String? = nil,
        audioTrackVideoId: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artists = artists
        self.album = album
        self.duration = duration
        self.thumbnailURL = thumbnailURL
        self.videoId = videoId
        self.isPlayable = isPlayable
        self.hasVideo = hasVideo
        self.musicVideoType = musicVideoType
        self.likeStatus = likeStatus
        self.isInLibrary = isInLibrary
        self.feedbackTokens = feedbackTokens
        self.isExplicit = isExplicit
        self.playlistSetVideoId = playlistSetVideoId
        self.audioTrackVideoId = audioTrackVideoId
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try container.decode(String.self, forKey: .id)
        self.title = try container.decode(String.self, forKey: .title)
        self.artists = try container.decode([Artist].self, forKey: .artists)
        self.album = try container.decodeIfPresent(Album.self, forKey: .album)
        self.duration = try container.decodeIfPresent(TimeInterval.self, forKey: .duration)
        self.thumbnailURL = try container.decodeIfPresent(URL.self, forKey: .thumbnailURL)
        self.videoId = try container.decode(String.self, forKey: .videoId)
        self.isPlayable = try container.decodeIfPresent(Bool.self, forKey: .isPlayable) ?? true
        self.hasVideo = try container.decodeIfPresent(Bool.self, forKey: .hasVideo)
        self.musicVideoType = try container.decodeIfPresent(MusicVideoType.self, forKey: .musicVideoType)
        self.likeStatus = try container.decodeIfPresent(LikeStatus.self, forKey: .likeStatus)
        self.isInLibrary = try container.decodeIfPresent(Bool.self, forKey: .isInLibrary)
        self.feedbackTokens = try container.decodeIfPresent(FeedbackTokens.self, forKey: .feedbackTokens)
        self.isExplicit = try container.decodeIfPresent(Bool.self, forKey: .isExplicit)
        self.playlistSetVideoId = try container.decodeIfPresent(String.self, forKey: .playlistSetVideoId)
        self.audioTrackVideoId = try container.decodeIfPresent(String.self, forKey: .audioTrackVideoId)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.id, forKey: .id)
        try container.encode(self.title, forKey: .title)
        try container.encode(self.artists, forKey: .artists)
        try container.encodeIfPresent(self.album, forKey: .album)
        try container.encodeIfPresent(self.duration, forKey: .duration)
        try container.encodeIfPresent(self.thumbnailURL, forKey: .thumbnailURL)
        try container.encode(self.videoId, forKey: .videoId)
        try container.encode(self.isPlayable, forKey: .isPlayable)
        try container.encodeIfPresent(self.hasVideo, forKey: .hasVideo)
        try container.encodeIfPresent(self.musicVideoType, forKey: .musicVideoType)
        try container.encodeIfPresent(self.likeStatus, forKey: .likeStatus)
        try container.encodeIfPresent(self.isInLibrary, forKey: .isInLibrary)
        try container.encodeIfPresent(self.feedbackTokens, forKey: .feedbackTokens)
        try container.encodeIfPresent(self.isExplicit, forKey: .isExplicit)
        try container.encodeIfPresent(self.playlistSetVideoId, forKey: .playlistSetVideoId)
        try container.encodeIfPresent(self.audioTrackVideoId, forKey: .audioTrackVideoId)
    }

    func replacingDisplayMetadata(title: String, artists: [Artist], thumbnailURL: URL?) -> Song {
        Song(
            id: self.id,
            title: title,
            artists: artists,
            album: self.album,
            duration: self.duration,
            thumbnailURL: thumbnailURL,
            videoId: self.videoId,
            isPlayable: self.isPlayable,
            hasVideo: self.hasVideo,
            musicVideoType: self.musicVideoType,
            likeStatus: self.likeStatus,
            isInLibrary: self.isInLibrary,
            feedbackTokens: self.feedbackTokens,
            isExplicit: self.isExplicit,
            playlistSetVideoId: self.playlistSetVideoId,
            audioTrackVideoId: self.audioTrackVideoId
        )
    }

    /// An ID-only song titled "Loading..." whose title, artists and artwork are filled in later.
    static func placeholder(videoId: String) -> Song {
        Song(
            id: videoId,
            title: "Loading...",
            artists: [],
            videoId: videoId
        )
    }

    /// Display string for artists (comma-separated).
    var artistsDisplay: String {
        self.artists.map(\.name).joined(separator: ", ")
    }

    /// Formatted duration string (e.g., "3:45").
    var durationDisplay: String {
        self.duration?.formattedDuration ?? "--:--"
    }

    /// YouTube's public video thumbnail as a fallback when the API doesn't provide one.
    var fallbackThumbnailURL: URL? {
        URL(string: "https://i.ytimg.com/vi/\(self.videoId)/hqdefault.jpg")
    }

    /// YouTube's public high-quality 16:9 thumbnail for wide video cards.
    var wideHighQualityThumbnailURL: URL? {
        var components = URLComponents(string: "https://i.ytimg.com/vi/\(self.videoId)/hq720.jpg")
        components?.queryItems = [URLQueryItem(name: "specto", value: "wide-v2")]
        return components?.url
    }
}

// MARK: - Hashable

extension Song {
    /// Equality is the compiler's, over every field: `@Observable` and SwiftUI skip an equal value, so
    /// a song that only gained its title or artwork has to differ from the one it replaces. Compare
    /// `videoId` to ask whether two songs are the same track.
    func hash(into hasher: inout Hasher) {
        hasher.combine(self.videoId)
    }
}

// MARK: Transferable

extension Song: Transferable {
    static var transferRepresentation: some TransferRepresentation {
        CodableRepresentation(for: Song.self, contentType: .data)
    }
}
