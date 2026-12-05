import Foundation

// MARK: - GuestLibraryCounts

/// How many items of each kind a Guest library holds, or a merge added, or a
/// transfer to Google sends (ADR-0072).
struct GuestLibraryCounts: Equatable, Sendable {
    var likedSongs = 0
    /// Own and saved playlists, in YouTube Music and YouTube.
    var playlists = 0
    var albums = 0
    var artists = 0
    var podcasts = 0
    var likedVideos = 0
    var watchLater = 0
    var channels = 0
    /// Plays and watches.
    var history = 0

    var total: Int {
        self.likedSongs + self.playlists + self.albums + self.artists + self.podcasts
            + self.likedVideos + self.watchLater + self.channels + self.history
    }

    var isEmpty: Bool {
        self.total == 0
    }

    /// What `library` and `history` hold.
    init(library: GuestLibrarySnapshot, history: GuestHistorySnapshot? = nil) {
        self.likedSongs = library.likedSongs.count
        self.playlists = library.playlists.count + library.savedPlaylists.count
            + library.videoPlaylists.count + library.savedVideoPlaylists.count
        self.albums = library.savedAlbums.count
        self.artists = library.artists.count
        self.podcasts = library.podcastShows.count
        self.likedVideos = library.likedVideos.count
        self.watchLater = library.watchLater.count
        self.channels = library.channels.count
        self.history = (history?.entries.count ?? 0) + (history?.videoEntries.count ?? 0)
    }

    init(
        likedSongs: Int = 0,
        playlists: Int = 0,
        albums: Int = 0,
        artists: Int = 0,
        podcasts: Int = 0,
        likedVideos: Int = 0,
        watchLater: Int = 0,
        channels: Int = 0,
        history: Int = 0
    ) {
        self.likedSongs = likedSongs
        self.playlists = playlists
        self.albums = albums
        self.artists = artists
        self.podcasts = podcasts
        self.likedVideos = likedVideos
        self.watchLater = watchLater
        self.channels = channels
        self.history = history
    }
}

// MARK: - GuestLibraryMerge

/// Adds one Guest library to another without losing anything (ADR-0072).
///
/// What the Guest already has wins: an item it has is kept as it is, a song
/// it disliked isn't liked by an import, and nothing is removed. Merging the
/// same library twice adds nothing the second time.
enum GuestLibraryMerge {
    /// Adds `incoming` to `library` and returns what was added. An own
    /// playlist with the same ID gets the songs or videos it lacks; it counts
    /// as added only when it is new.
    @discardableResult
    static func merge(_ incoming: GuestLibrarySnapshot, into library: inout GuestLibrarySnapshot) -> GuestLibraryCounts {
        var added = GuestLibraryCounts()
        added.likedSongs = self.mergeRatings(incoming, into: &library)
        added.playlists = self.mergePlaylists(incoming.playlists, into: &library.playlists)
            + self.mergeVideoPlaylists(incoming.videoPlaylists, into: &library.videoPlaylists)
        added.playlists += self.appendNew(incoming.savedPlaylists, to: &library.savedPlaylists) {
            LibraryContentIdentity.playlistKey(for: $0.id)
        }
        added.playlists += self.appendNew(incoming.savedVideoPlaylists, to: &library.savedVideoPlaylists) {
            LibraryContentIdentity.playlistKey(for: $0.playlistId)
        }
        added.albums = self.mergeAlbums(incoming.savedAlbums, into: &library.savedAlbums)
        added.artists = self.appendNew(incoming.artists, to: &library.artists) {
            LibraryContentIdentity.artistKey(for: $0.id)
        }
        added.podcasts = self.appendNew(incoming.podcastShows, to: &library.podcastShows) { $0.id }
        added.likedVideos = self.mergeVideoRatings(incoming, into: &library)
        added.watchLater = self.mergeDated(incoming.watchLater, into: &library.watchLater, key: \.video.videoId, date: \.addedAt)
        added.channels = self.mergeDated(incoming.channels, into: &library.channels, key: \.channelId, date: \.subscribedAt)
        return added
    }

    /// Adds `incoming` plays and watches to `history`, newest first, and keeps
    /// the newest `limit` of each. Returns how many of the added entries stayed.
    @discardableResult
    static func merge(_ incoming: GuestHistorySnapshot, into history: inout GuestHistorySnapshot, limit: Int) -> Int {
        let plays = self.mergeHistory(
            incoming.entries,
            into: &history.entries,
            limit: limit,
            identity: { "\($0.song.videoId)|\($0.playedAt.timeIntervalSince1970)" },
            date: \.playedAt
        )
        let watches = self.mergeHistory(
            incoming.videoEntries,
            into: &history.videoEntries,
            limit: limit,
            identity: { "\($0.video.videoId)|\($0.watchedAt.timeIntervalSince1970)" },
            date: \.watchedAt
        )
        return plays + watches
    }

    // MARK: - Ratings

    private static func mergeRatings(_ incoming: GuestLibrarySnapshot, into library: inout GuestLibrarySnapshot) -> Int {
        let disliked = Set(library.dislikedVideoIds)
        let liked = incoming.likedSongs.filter { !disliked.contains($0.song.videoId) }
        let added = self.mergeDated(liked, into: &library.likedSongs, key: \.song.videoId, date: \.likedAt)
        let likedIDs = Set(library.likedSongs.map(\.song.videoId))
        var dislikedIDs = disliked
        for videoId in incoming.dislikedVideoIds where !likedIDs.contains(videoId) && dislikedIDs.insert(videoId).inserted {
            library.dislikedVideoIds.append(videoId)
        }
        return added
    }

    private static func mergeVideoRatings(_ incoming: GuestLibrarySnapshot, into library: inout GuestLibrarySnapshot) -> Int {
        let disliked = Set(library.dislikedYouTubeVideoIds)
        let liked = incoming.likedVideos.filter { !disliked.contains($0.video.videoId) }
        let added = self.mergeDated(liked, into: &library.likedVideos, key: \.video.videoId, date: \.addedAt)
        let likedIDs = Set(library.likedVideos.map(\.video.videoId))
        var dislikedIDs = disliked
        for videoId in incoming.dislikedYouTubeVideoIds where !likedIDs.contains(videoId) && dislikedIDs.insert(videoId).inserted {
            library.dislikedYouTubeVideoIds.append(videoId)
        }
        return added
    }

    // MARK: - Playlists

    private static func mergePlaylists(_ incoming: [GuestPlaylist], into playlists: inout [GuestPlaylist]) -> Int {
        var added = 0
        for playlist in incoming {
            guard GuestPlaylistID.isLocal(playlist.id) else { continue }
            if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
                var present = Set(playlists[index].entries.map(\.song.videoId))
                let missing = playlist.entries.filter { present.insert($0.song.videoId).inserted }
                guard !missing.isEmpty else { continue }
                playlists[index].entries += missing
                playlists[index].updatedAt = max(playlists[index].updatedAt, playlist.updatedAt)
            } else {
                playlists.append(playlist)
                added += 1
            }
        }
        return added
    }

    private static func mergeVideoPlaylists(_ incoming: [GuestVideoPlaylist], into playlists: inout [GuestVideoPlaylist]) -> Int {
        var added = 0
        for playlist in incoming {
            guard GuestPlaylistID.isLocal(playlist.id) else { continue }
            if let index = playlists.firstIndex(where: { $0.id == playlist.id }) {
                var present = Set(playlists[index].entries.map(\.video.videoId))
                let missing = playlist.entries.filter { present.insert($0.video.videoId).inserted }
                guard !missing.isEmpty else { continue }
                playlists[index].entries += missing
                playlists[index].updatedAt = max(playlists[index].updatedAt, playlist.updatedAt)
            } else {
                playlists.append(playlist)
                added += 1
            }
        }
        return added
    }

    private static func mergeAlbums(_ incoming: [Album], into albums: inout [Album]) -> Int {
        var ids = Set(albums.map(\.id))
        var targets = Set(albums.compactMap(\.libraryTargetId))
        var added = 0
        for album in incoming {
            guard !ids.contains(album.id) else { continue }
            if let target = album.libraryTargetId, targets.contains(target) {
                continue
            }
            albums.append(album)
            ids.insert(album.id)
            if let target = album.libraryTargetId {
                targets.insert(target)
            }
            added += 1
        }
        return added
    }

    // MARK: - Helpers

    /// Appends the items whose key `items` doesn't have yet, in order.
    private static func appendNew<Item>(_ incoming: [Item], to items: inout [Item], key: (Item) -> String) -> Int {
        var keys = Set(items.map(key))
        var added = 0
        for item in incoming where keys.insert(key(item)).inserted {
            items.append(item)
            added += 1
        }
        return added
    }

    /// Adds the items whose key `items` doesn't have yet and orders the list
    /// newest first; items with the same date keep their order.
    private static func mergeDated<Item>(
        _ incoming: [Item],
        into items: inout [Item],
        key: KeyPath<Item, String>,
        date: KeyPath<Item, Date>
    ) -> Int {
        let before = items.count
        _ = self.appendNew(incoming, to: &items) { $0[keyPath: key] }
        let added = items.count - before
        if added > 0 {
            items = self.newestFirst(items, date: date)
        }
        return added
    }

    private static func mergeHistory<Entry>(
        _ incoming: [Entry],
        into entries: inout [Entry],
        limit: Int,
        identity: (Entry) -> String,
        date: KeyPath<Entry, Date>
    ) -> Int {
        let before = entries.count
        _ = self.appendNew(incoming, to: &entries, key: identity)
        guard entries.count > before else { return 0 }
        let addedKeys = Set(entries[before...].map(identity))
        entries = Array(self.newestFirst(entries, date: date).prefix(max(limit, 0)))
        return entries.count(where: { addedKeys.contains(identity($0)) })
    }

    /// A stable sort, newest first.
    private static func newestFirst<Item>(_ items: [Item], date: KeyPath<Item, Date>) -> [Item] {
        items.enumerated()
            .sorted { lhs, rhs in
                let lhsDate = lhs.element[keyPath: date]
                let rhsDate = rhs.element[keyPath: date]
                return lhsDate == rhsDate ? lhs.offset < rhs.offset : lhsDate > rhsDate
            }
            .map(\.element)
    }
}
