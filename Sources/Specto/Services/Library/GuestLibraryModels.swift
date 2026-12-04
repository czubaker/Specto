import Foundation

// MARK: - GuestLibrarySnapshot

/// Everything the Guest keeps on this Mac in place of a Google account's library.
///
/// The models are the ones the server responses already produce, stripped of
/// account-only fields (feedback tokens, like status, playlist set IDs), so the
/// existing screens show local items without knowing where they came from.
struct GuestLibrarySnapshot: Codable, Equatable {
    /// 2 adds YouTube's collections. A Specto that only knows 1 then leaves the
    /// file alone instead of rewriting it without them.
    static let currentVersion = 2

    var version = Self.currentVersion
    /// Liked songs, newest first.
    var likedSongs: [GuestLikedSong] = []
    /// Disliked video IDs, newest first.
    var dislikedVideoIds: [String] = []
    /// Playlists the Guest made, in the order they were created, newest first.
    var playlists: [GuestPlaylist] = []
    /// Other people's playlists saved to the library, newest first.
    var savedPlaylists: [Playlist] = []
    /// Albums saved to the library, newest first.
    var savedAlbums: [Album] = []
    /// Artists the Guest subscribed to, newest first.
    var artists: [Artist] = []
    /// Podcast shows the Guest subscribed to, newest first.
    var podcastShows: [PodcastShow] = []

    // YouTube (version 2)

    /// Liked videos, newest first.
    var likedVideos: [GuestVideoEntry] = []
    /// Disliked YouTube video IDs, newest first.
    var dislikedYouTubeVideoIds: [String] = []
    /// Watch Later, newest first.
    var watchLater: [GuestVideoEntry] = []
    /// YouTube playlists the Guest made, newest first.
    var videoPlaylists: [GuestVideoPlaylist] = []
    /// Other people's YouTube playlists saved to the library, newest first.
    var savedVideoPlaylists: [GuestSavedVideoPlaylist] = []
    /// Channels the Guest subscribed to, newest first.
    var channels: [GuestChannel] = []
}

extension GuestLibrarySnapshot {
    private enum CodingKeys: String, CodingKey {
        case version, likedSongs, dislikedVideoIds, playlists, savedPlaylists, savedAlbums, artists, podcastShows
        case likedVideos, dislikedYouTubeVideoIds, watchLater, videoPlaylists, savedVideoPlaylists, channels
    }

    /// Collections a file doesn't have yet start empty, so a version 1 file
    /// loads as it is.
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decode(Int.self, forKey: .version)
        self.likedSongs = try container.decodeIfPresent([GuestLikedSong].self, forKey: .likedSongs) ?? []
        self.dislikedVideoIds = try container.decodeIfPresent([String].self, forKey: .dislikedVideoIds) ?? []
        self.playlists = try container.decodeIfPresent([GuestPlaylist].self, forKey: .playlists) ?? []
        self.savedPlaylists = try container.decodeIfPresent([Playlist].self, forKey: .savedPlaylists) ?? []
        self.savedAlbums = try container.decodeIfPresent([Album].self, forKey: .savedAlbums) ?? []
        self.artists = try container.decodeIfPresent([Artist].self, forKey: .artists) ?? []
        self.podcastShows = try container.decodeIfPresent([PodcastShow].self, forKey: .podcastShows) ?? []
        self.likedVideos = try container.decodeIfPresent([GuestVideoEntry].self, forKey: .likedVideos) ?? []
        self.dislikedYouTubeVideoIds = try container.decodeIfPresent(
            [String].self,
            forKey: .dislikedYouTubeVideoIds
        ) ?? []
        self.watchLater = try container.decodeIfPresent([GuestVideoEntry].self, forKey: .watchLater) ?? []
        self.videoPlaylists = try container.decodeIfPresent([GuestVideoPlaylist].self, forKey: .videoPlaylists) ?? []
        self.savedVideoPlaylists = try container.decodeIfPresent(
            [GuestSavedVideoPlaylist].self,
            forKey: .savedVideoPlaylists
        ) ?? []
        self.channels = try container.decodeIfPresent([GuestChannel].self, forKey: .channels) ?? []
    }
}

// MARK: - GuestLikedSong

struct GuestLikedSong: Codable, Equatable {
    var song: Song
    let likedAt: Date
}

// MARK: - GuestPlaylist

/// A playlist that exists only on this Mac.
struct GuestPlaylist: Codable, Equatable, Identifiable {
    struct Entry: Codable, Equatable, Identifiable {
        /// Stands in for YouTube's `setVideoId`, so a song can appear twice and
        /// the right occurrence is removed.
        let id: String
        var song: Song
        let addedAt: Date
    }

    let id: String
    var title: String
    var description: String?
    let createdAt: Date
    var updatedAt: Date
    var entries: [Entry]
}

// MARK: - GuestHistoryEntry

struct GuestHistoryEntry: Codable, Equatable, Identifiable {
    let id: String
    var song: Song
    let playedAt: Date
}

// MARK: - GuestHistorySnapshot

struct GuestHistorySnapshot: Codable, Equatable {
    var version = GuestLibrarySnapshot.currentVersion
    /// Plays, newest first.
    var entries: [GuestHistoryEntry] = []
    /// YouTube videos watched, newest first (version 2).
    var videoEntries: [GuestWatchEntry] = []
}

extension GuestHistorySnapshot {
    private enum CodingKeys: String, CodingKey {
        case version, entries, videoEntries
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.version = try container.decode(Int.self, forKey: .version)
        self.entries = try container.decodeIfPresent([GuestHistoryEntry].self, forKey: .entries) ?? []
        self.videoEntries = try container.decodeIfPresent([GuestWatchEntry].self, forKey: .videoEntries) ?? []
    }
}

// MARK: - GuestPlaylistID

enum GuestPlaylistID {
    /// Local playlist IDs can't collide with YouTube's, which never contain a colon.
    static let prefix = "specto-local:"

    static func make() -> String {
        self.prefix + UUID().uuidString.lowercased()
    }

    static func isLocal(_ playlistId: String) -> Bool {
        self.normalized(playlistId).hasPrefix(self.prefix)
    }

    /// Drops the `VL` browse prefix some callers add to playlist IDs.
    static func normalized(_ playlistId: String) -> String {
        playlistId.hasPrefix("VL" + self.prefix) ? String(playlistId.dropFirst(2)) : playlistId
    }
}

// MARK: - Song + Guest

extension Song {
    /// The song as the Guest stores it: no account-only fields.
    var strippedForGuestLibrary: Song {
        var song = self
        song.likeStatus = nil
        song.isInLibrary = nil
        song.feedbackTokens = nil
        song.playlistSetVideoId = nil
        return song
    }

    /// A placeholder until the real title arrives, so an ID alone still shows a row.
    static func guestPlaceholder(videoId: String) -> Song {
        Song(id: videoId, title: videoId, artists: [], videoId: videoId)
    }

    var isGuestPlaceholder: Bool {
        self.title == self.videoId && self.artists.isEmpty
    }
}
