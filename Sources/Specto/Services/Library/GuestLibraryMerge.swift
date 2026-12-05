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
            identity: { "\($0.song.videoId)|\(self.wholeSeconds($0.playedAt))" },
            date: \.playedAt
        )
        // Takeout's watches carry no position, so a newer one keeps the
        // Guest's: playback resumes from the latest entry for a video, and a
        // latest entry at 0, started over, keeps that too.
        var positions: [String: (position: Double, duration: Double?)] = [:]
        for entry in history.videoEntries.sorted(by: { $0.watchedAt > $1.watchedAt })
            where positions[entry.video.videoId] == nil
        {
            positions[entry.video.videoId] = (entry.position, entry.duration)
        }
        let incomingWatches = incoming.videoEntries.map { entry in
            guard entry.position <= 0, let known = positions[entry.video.videoId] else { return entry }
            var entry = entry
            entry.position = known.position
            entry.duration = entry.duration ?? known.duration
            return entry
        }
        let watches = self.mergeHistory(
            incomingWatches,
            into: &history.videoEntries,
            limit: limit,
            identity: { "\($0.video.videoId)|\(self.wholeSeconds($0.watchedAt))" },
            date: \.watchedAt
        )
        return plays + watches
    }

    /// Library files keep times to the second, so a play read back from one
    /// matches the play it was written from.
    private static func wholeSeconds(_ date: Date) -> Int64 {
        Int64(date.timeIntervalSince1970.rounded(.down))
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
                let missing = self.missingOccurrences(
                    of: playlist.entries,
                    in: playlists[index].entries,
                    key: \.song.videoId,
                    id: \.id
                ) { entry, id in
                    GuestPlaylist.Entry(id: id, song: entry.song, addedAt: entry.addedAt)
                }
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
                let missing = self.missingOccurrences(
                    of: playlist.entries,
                    in: playlists[index].entries,
                    key: \.video.videoId,
                    id: \.id
                ) { entry, id in
                    GuestVideoPlaylist.Entry(id: id, video: entry.video, addedAt: entry.addedAt)
                }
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

    /// The incoming entries a playlist lacks, counting each video as often as
    /// it appears: a playlist ends with each video as many times as it has
    /// in whichever holds more, whether or not it existed before. An entry
    /// whose ID the playlist already uses, as when the Guest removed an
    /// earlier occurrence, comes in under a new one, so removing it later
    /// removes only it.
    private static func missingOccurrences<Entry>(
        of incoming: [Entry],
        in entries: [Entry],
        key: KeyPath<Entry, String>,
        id: KeyPath<Entry, String>,
        renamed: (Entry, String) -> Entry
    ) -> [Entry] {
        var present: [String: Int] = [:]
        for entry in entries {
            present[entry[keyPath: key], default: 0] += 1
        }
        var ids = Set(entries.map { $0[keyPath: id] })
        var seen: [String: Int] = [:]
        return incoming.compactMap { entry in
            let videoId = entry[keyPath: key]
            seen[videoId, default: 0] += 1
            guard (seen[videoId] ?? 0) > (present[videoId] ?? 0) else { return nil }
            guard ids.insert(entry[keyPath: id]).inserted else {
                let newID = UUID().uuidString.lowercased()
                ids.insert(newID)
                return renamed(entry, newID)
            }
            return entry
        }
    }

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
