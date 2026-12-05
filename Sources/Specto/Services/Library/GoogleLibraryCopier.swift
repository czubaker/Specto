import Foundation

// MARK: - GoogleLibraryCopier

/// Reads the signed-in Google account's library with read-only requests and
/// returns it as a Guest library, for the Guest to merge (ADR-0072).
///
/// YouTube Music: liked songs (every page, up to a limit), the library's own
/// playlists with their songs, saved playlists and albums, artists, and
/// podcasts. YouTube: subscriptions, liked videos and Watch Later, and the
/// account's playlists not already read from YouTube Music, as far as the
/// first page of each that YouTube sends. History stays with Google: YouTube's
/// history pages carry no times to sort plays by.
///
/// Every request is a read. Each one runs under the library's account
/// boundary, and the copy stops once the account changes.
@MainActor
struct GoogleLibraryCopier {
    let musicClient: any YTMusicClientProtocol
    let videoClient: any YouTubeClientProtocol
    /// False once the account the copy started with is gone.
    let isCurrent: @MainActor () -> Bool
    var now: () -> Date = Date.init
    /// Called with the number of items read so far.
    var progress: @MainActor (Int) -> Void = { _ in }

    static let maximumLikedSongPages = 100
    static let maximumPlaylists = 200
    /// Playlists that are views of the account, not lists it keeps: liked
    /// music, episodes for later, liked videos, and Watch Later.
    static let skippedPlaylistKeys: Set = ["LM", "SE", "LL", "WL"]

    struct Result: Equatable {
        var library: GuestLibrarySnapshot
        /// Parts of the library that couldn't be read, such as a playlist.
        var failures: Int
    }

    func copy() async throws -> Result {
        var library = GuestLibrarySnapshot()
        var failures = 0
        let start = self.now()
        var copiedPlaylistKeys = Set<String>()

        if try await self.attempt({
            let liked = try await self.likedSongs(at: start)
            library.likedSongs = liked.songs
            if liked.isPartial {
                failures += 1
            }
        }) == false {
            failures += 1
        }
        self.progress(GuestLibraryCounts(library: library).total)

        var content: LibraryContentParser.LibraryContent?
        if try await self.attempt({ content = try await self.read { try await self.musicClient.getLibraryContent() } }) == false {
            failures += 1
        }
        if let content {
            failures += try await self.addMusicLibrary(content, at: start, into: &library, copied: &copiedPlaylistKeys)
        }
        self.progress(GuestLibraryCounts(library: library).total)

        if try await self.attempt({
            let channels = try await self.read { try await self.videoClient.getSubscribedChannels() }
            library.channels = channels.enumerated().map { index, channel in
                GuestChannel(channel, subscribedAt: Self.date(start, index))
            }
        }) == false {
            failures += 1
        }
        if try await self.attempt({ library.likedVideos = try await self.videos(inPlaylist: "LL", at: start) }) == false {
            failures += 1
        }
        if try await self.attempt({ library.watchLater = try await self.videos(inPlaylist: "WL", at: start) }) == false {
            failures += 1
        }
        self.progress(GuestLibraryCounts(library: library).total)

        var playlists: [YouTubePlaylist] = []
        if try await self.attempt({ playlists = try await self.read { try await self.videoClient.getUserPlaylists() } }) == false {
            failures += 1
        }
        for playlist in playlists.prefix(Self.maximumPlaylists) {
            let key = LibraryContentIdentity.playlistKey(for: playlist.playlistId)
            guard !Self.skippedPlaylistKeys.contains(key), !GuestPlaylistID.isLocal(key), copiedPlaylistKeys.insert(key).inserted
            else { continue }
            let added = try await self.attempt {
                let detail = try await self.read { try await self.videoClient.getPlaylist(playlistId: playlist.playlistId) }
                // YouTube offers Save only on playlists the account doesn't own.
                if detail.isSavedToLibrary == true {
                    library.savedVideoPlaylists.append(GuestSavedVideoPlaylist(playlist, savedAt: start))
                } else {
                    library.videoPlaylists.append(GuestVideoPlaylist(
                        id: GuestPlaylistID.prefix + "google-" + key,
                        title: playlist.title,
                        createdAt: start,
                        updatedAt: start,
                        entries: detail.videos.enumerated().map { index, video in
                            GuestVideoPlaylist.Entry(id: "google-\(index)-\(video.videoId)", video: GuestVideo(video), addedAt: start)
                        }
                    ))
                }
            }
            if !added {
                failures += 1
            }
            self.progress(GuestLibraryCounts(library: library).total)
        }
        return Result(library: library, failures: failures)
    }

    // MARK: YouTube Music

    /// The liked songs, page by page. A later page that fails keeps the
    /// pages already read, and the result says it's partial.
    private func likedSongs(at start: Date) async throws -> (songs: [GuestLikedSong], isPartial: Bool) {
        var response = try await self.read { try await self.musicClient.getLikedSongs() }
        var songs = response.songs
        var pages = 1
        var isPartial = false
        while response.hasMore, pages < Self.maximumLikedSongPages {
            var next: LikedSongsResponse?
            if try await self.attempt({ next = try await self.read { try await self.musicClient.getLikedSongsContinuation() } }) == false {
                isPartial = true
                break
            }
            guard let next else { break }
            songs += next.songs
            response = next
            pages += 1
        }
        var seen = Set<String>()
        // Newest first, as YouTube Music lists them.
        let liked = songs.filter { seen.insert($0.videoId).inserted }.enumerated().map { index, song in
            GuestLikedSong(song: song.strippedForGuestLibrary, likedAt: Self.date(start, index))
        }
        return (liked, isPartial)
    }

    /// Adds the library's playlists, albums, artists, and podcasts; returns
    /// how many playlists couldn't be read.
    private func addMusicLibrary(
        _ content: LibraryContentParser.LibraryContent,
        at start: Date,
        into library: inout GuestLibrarySnapshot,
        copied: inout Set<String>
    ) async throws -> Int {
        var failures = 0
        for playlist in content.playlists.prefix(Self.maximumPlaylists) {
            let key = LibraryContentIdentity.playlistKey(for: playlist.id)
            guard !Self.skippedPlaylistKeys.contains(key), !playlist.isUploadedSongs, !playlist.isAlbum,
                  !GuestPlaylistID.isLocal(key), !copied.contains(key)
            else { continue }
            guard playlist.canDelete else {
                library.savedPlaylists.append(playlist)
                copied.insert(key)
                continue
            }
            // The account's own playlist may be private, which the Guest
            // couldn't open: its songs are copied.
            let added = try await self.attempt {
                let songs = try await self.read { try await self.musicClient.getPlaylistAllTracks(playlistId: playlist.id) }
                library.playlists.append(GuestPlaylist(
                    id: GuestPlaylistID.prefix + "google-" + key,
                    title: playlist.title,
                    description: playlist.description,
                    createdAt: start,
                    updatedAt: start,
                    entries: songs.enumerated().map { index, song in
                        GuestPlaylist.Entry(id: "google-\(index)-\(song.videoId)", song: song.strippedForGuestLibrary, addedAt: start)
                    }
                ))
            }
            // A playlist that couldn't be read here is tried from YouTube.
            if added {
                copied.insert(key)
            } else {
                failures += 1
            }
            self.progress(GuestLibraryCounts(library: library).total)
        }
        library.savedAlbums = content.albums
        library.artists = content.artists.map { artist in
            Artist(
                id: Artist.publicChannelId(for: artist.id) ?? artist.id,
                name: artist.name,
                thumbnailURL: artist.thumbnailURL,
                subtitle: artist.subtitle,
                profileKind: artist.profileKind
            )
        }
        library.podcastShows = content.podcastShows
        return failures
    }

    // MARK: YouTube

    private func videos(inPlaylist playlistId: String, at start: Date) async throws -> [GuestVideoEntry] {
        let detail = try await self.read { try await self.videoClient.getPlaylist(playlistId: playlistId) }
        return detail.videos.enumerated().map { index, video in
            GuestVideoEntry(video: GuestVideo(video), addedAt: Self.date(start, index))
        }
    }

    // MARK: Helpers

    /// Runs one read under the account boundary, and only while the account
    /// is the one the copy started with.
    private func read<Value>(_ operation: @MainActor @escaping () async throws -> Value) async throws -> Value {
        guard self.isCurrent() else { throw CancellationError() }
        let attempt = TransferAttempt()
        let value: Value
        do {
            value = try await LibraryMutationActions.withAccountBoundaryTracking {
                try await attempt.run(operation)
            }
        } catch {
            // An expired session begins an account boundary itself, which
            // turns the client's error into a cancellation; it still ends
            // the copy as an expired session, which asks for a sign-in.
            if attempt.sessionExpired, !Task.isCancelled {
                throw YTMusicError.authExpired
            }
            throw error
        }
        guard self.isCurrent() else { throw CancellationError() }
        return value
    }

    /// False when `body` failed for a reason that leaves the rest worth
    /// reading. An expired session and a cancelled copy end it.
    private func attempt(_ body: () async throws -> Void) async throws -> Bool {
        do {
            try await body()
            return true
        } catch {
            if case .authExpired = error as? YTMusicError, !Task.isCancelled {
                throw error
            }
            if error is CancellationError || Task.isCancelled || !self.isCurrent() {
                throw CancellationError()
            }
            return false
        }
    }

    /// Keeps a list's order once it's sorted newest first.
    private static func date(_ start: Date, _ index: Int) -> Date {
        start.addingTimeInterval(-Double(index) / 1000)
    }
}
