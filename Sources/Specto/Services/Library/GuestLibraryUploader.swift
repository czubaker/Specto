import Foundation

// MARK: - GuestLibraryUploadItem

/// One change the Guest's library asks of a Google account (ADR-0072).
enum GuestLibraryUploadItem: Equatable {
    case likeSong(videoId: String)
    /// One of the Guest's own playlists, created as a new private playlist.
    case createPlaylist(guestPlaylistId: String, title: String, description: String?, videoIds: [String])
    /// A saved playlist, or an album by its library target.
    case savePlaylist(playlistId: String)
    case subscribeToArtist(channelId: String)
    case subscribeToPodcast(showId: String)
    case likeVideo(videoId: String)
    case addToWatchLater(videoId: String)
    case subscribeToChannel(channelId: String)
    case saveVideoPlaylist(playlistId: String)
}

// MARK: - GuestLibraryUploadPlan

/// Everything the Guest's library would add to a Google account, worked out
/// before anything is sent, so the confirmation can say what will happen.
///
/// Likes, Watch Later, subscriptions, saved playlists and albums go to the
/// account; own playlists, from YouTube Music and YouTube, become new
/// private playlists. Dislikes and history stay on this Mac: YouTube keeps
/// history only as videos play. What YouTube keeps once for both apps is
/// sent once: a song the Guest liked in both, an artist that is also a
/// subscribed channel, a playlist saved in both. Own playlists the account
/// already has (`GuestPlaylistLedger`) aren't created again.
struct GuestLibraryUploadPlan: Equatable {
    let items: [GuestLibraryUploadItem]
    let counts: GuestLibraryCounts

    var isEmpty: Bool {
        self.items.isEmpty
    }

    /// `skippingPlaylists` holds own playlist IDs the account already has.
    init(library: GuestLibrarySnapshot, skippingPlaylists: Set<String> = []) {
        var items: [GuestLibraryUploadItem] = []
        var counts = GuestLibraryCounts()

        // Oldest first, so the account lists them in the Guest's order.
        var likedVideoIDs = Set<String>()
        for liked in library.likedSongs.reversed() where likedVideoIDs.insert(liked.song.videoId).inserted {
            items.append(.likeSong(videoId: liked.song.videoId))
            counts.likedSongs += 1
        }
        for playlist in library.playlists.reversed() where !skippingPlaylists.contains(playlist.id) {
            items.append(.createPlaylist(
                guestPlaylistId: playlist.id,
                title: playlist.title,
                description: playlist.description,
                videoIds: playlist.entries.map(\.song.videoId)
            ))
            counts.playlists += 1
        }
        var savedPlaylistKeys = Set<String>()
        for playlist in library.savedPlaylists.reversed() {
            let key = LibraryContentIdentity.playlistKey(for: playlist.id)
            guard !GuestPlaylistID.isLocal(key), savedPlaylistKeys.insert(key).inserted else { continue }
            items.append(.savePlaylist(playlistId: playlist.id))
            counts.playlists += 1
        }
        for album in library.savedAlbums.reversed() {
            guard let target = album.libraryTargetId, savedPlaylistKeys.insert(target).inserted else { continue }
            items.append(.savePlaylist(playlistId: target))
            counts.albums += 1
        }
        var channelIDs = Set<String>()
        for artist in library.artists.reversed() {
            let channelId = Artist.publicChannelId(for: artist.id) ?? artist.id
            guard channelIDs.insert(channelId).inserted else { continue }
            items.append(.subscribeToArtist(channelId: channelId))
            counts.artists += 1
        }
        for show in library.podcastShows.reversed() {
            items.append(.subscribeToPodcast(showId: show.id))
            counts.podcasts += 1
        }
        for entry in library.likedVideos.reversed() where likedVideoIDs.insert(entry.video.videoId).inserted {
            items.append(.likeVideo(videoId: entry.video.videoId))
            counts.likedVideos += 1
        }
        var watchLaterIDs = Set<String>()
        for entry in library.watchLater.reversed() where watchLaterIDs.insert(entry.video.videoId).inserted {
            items.append(.addToWatchLater(videoId: entry.video.videoId))
            counts.watchLater += 1
        }
        for channel in library.channels.reversed() where channelIDs.insert(channel.channelId).inserted {
            items.append(.subscribeToChannel(channelId: channel.channelId))
            counts.channels += 1
        }
        for playlist in library.videoPlaylists.reversed() where !skippingPlaylists.contains(playlist.id) {
            items.append(.createPlaylist(
                guestPlaylistId: playlist.id,
                title: playlist.title,
                description: nil,
                videoIds: playlist.entries.map(\.video.videoId)
            ))
            counts.playlists += 1
        }
        for playlist in library.savedVideoPlaylists.reversed() {
            let key = LibraryContentIdentity.playlistKey(for: playlist.playlistId)
            guard !GuestPlaylistID.isLocal(key), savedPlaylistKeys.insert(key).inserted else { continue }
            items.append(.saveVideoPlaylist(playlistId: playlist.playlistId))
            counts.playlists += 1
        }
        self.items = items
        self.counts = counts
    }
}

// MARK: - GuestLibraryUploader

/// Sends a plan to the signed-in Google account, one request at a time, after
/// the person confirmed it (ADR-0072).
///
/// Each request runs under the library's account boundary, and sending stops
/// once the account changes or the session expires. A request that fails for
/// another reason is counted and the rest go on. The Guest keeps its library.
@MainActor
struct GuestLibraryUploader {
    let musicClient: any YTMusicClientProtocol
    let videoClient: any YouTubeClientProtocol
    /// False once the account the transfer started with is gone.
    let isCurrent: @MainActor () -> Bool
    /// The wait between requests, so a large library isn't sent in a burst.
    var pause: Duration = .milliseconds(250)
    /// Called with the number of items handled so far.
    var progress: @MainActor (Int) -> Void = { _ in }
    /// Called with a Guest playlist's ID once the account has it.
    var playlistCreated: @MainActor (String) -> Void = { _ in }

    struct Result: Equatable {
        enum Outcome: Equatable {
            case finished
            /// The account changed or the transfer was cancelled.
            case stopped
            /// The session expired; signing in again lets the rest be sent.
            case signInRequired
        }

        var sent = 0
        var failed = 0
        var outcome = Outcome.finished
    }

    func send(_ plan: GuestLibraryUploadPlan) async -> Result {
        var result = Result()
        for (index, item) in plan.items.enumerated() {
            guard !Task.isCancelled, self.isCurrent() else {
                result.outcome = .stopped
                break
            }
            do {
                try await LibraryMutationActions.withAccountBoundaryTracking {
                    try await self.perform(item)
                }
                result.sent += 1
                if case let .createPlaylist(guestPlaylistId, _, _, _) = item {
                    self.playlistCreated(guestPlaylistId)
                }
            } catch {
                if error is CancellationError || Task.isCancelled || !self.isCurrent() {
                    result.outcome = .stopped
                    break
                }
                if case .authExpired = error as? YTMusicError {
                    result.outcome = .signInRequired
                    break
                }
                result.failed += 1
            }
            self.progress(index + 1)
            if index < plan.items.count - 1, self.pause > .zero {
                do {
                    try await Task.sleep(for: self.pause)
                } catch {
                    result.outcome = .stopped
                    break
                }
            }
        }
        if result.sent > 0 {
            // The account's Library and lists change; nothing cached may
            // show them as they were.
            APICache.shared.invalidateAll()
            URLCache.shared.removeAllCachedResponses()
        }
        return result
    }

    private func perform(_ item: GuestLibraryUploadItem) async throws {
        switch item {
        case let .likeSong(videoId):
            try await self.musicClient.rateSong(videoId: videoId, rating: .like)
        case let .createPlaylist(_, title, description, videoIds):
            _ = try await self.musicClient.createPlaylist(
                title: title,
                description: description,
                privacyStatus: .private,
                videoIds: videoIds
            )
        case let .savePlaylist(playlistId):
            try await self.musicClient.subscribeToPlaylist(playlistId: playlistId)
        case let .subscribeToArtist(channelId):
            try await self.musicClient.subscribeToArtist(channelId: channelId)
        case let .subscribeToPodcast(showId):
            try await self.musicClient.subscribeToPodcast(showId: showId)
        case let .likeVideo(videoId):
            try await self.videoClient.rateVideo(videoId: videoId, rating: .like)
        case let .addToWatchLater(videoId):
            try await self.videoClient.addToWatchLater(videoId: videoId)
        case let .subscribeToChannel(channelId):
            try await self.videoClient.setSubscribed(true, channelId: channelId)
        case let .saveVideoPlaylist(playlistId):
            try await self.videoClient.setPlaylistSaved(true, playlistId: playlistId)
        }
    }
}
