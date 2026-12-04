import Foundation

// MARK: - GuestLibrarySnapshot

/// Everything the Guest keeps on this Mac in place of a Google account's library.
///
/// The models are the ones the server responses already produce, stripped of
/// account-only fields (feedback tokens, like status, playlist set IDs), so the
/// existing screens show local items without knowing where they came from.
struct GuestLibrarySnapshot: Codable, Equatable {
    static let currentVersion = 1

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
