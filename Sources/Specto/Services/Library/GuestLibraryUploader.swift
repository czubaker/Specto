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
        // A playlist copied from both apps can sit in both lists under one
        // ID; it is created once, with the videos of both copies.
        var ownPlaylistIDs = skippingPlaylists
        let videoPlaylistsByID = Dictionary(library.videoPlaylists.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for playlist in library.playlists.reversed() where ownPlaylistIDs.insert(playlist.id).inserted {
            items.append(.createPlaylist(
                guestPlaylistId: playlist.id,
                title: playlist.title,
                description: playlist.description,
                videoIds: Self.videoIDs(of: playlist, sharingIDWith: videoPlaylistsByID[playlist.id])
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
        for playlist in library.videoPlaylists.reversed() where ownPlaylistIDs.insert(playlist.id).inserted {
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

    /// A playlist's songs, then the videos only its YouTube copy under the
    /// same ID holds.
    private static func videoIDs(of playlist: GuestPlaylist, sharingIDWith twin: GuestVideoPlaylist?) -> [String] {
        let songs = playlist.entries.map(\.song.videoId)
        guard let twin else { return songs }
        return songs + self.extraOccurrences(of: twin.entries.map(\.video.videoId), beyond: songs)
    }

    /// The IDs in `incoming` beyond as many times as `ids` holds each, in
    /// order, as the merge counts repeated songs.
    private static func extraOccurrences(of incoming: [String], beyond ids: [String]) -> [String] {
        var counts: [String: Int] = [:]
        for id in ids {
            counts[id, default: 0] += 1
        }
        return incoming.filter { id in
            guard let count = counts[id], count > 0 else { return true }
            counts[id] = count - 1
            return false
        }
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
    /// Called with a Guest playlist's ID once the account has it, or may
    /// have it, so it isn't sent to the account again.
    var playlistCreated: @MainActor (String) -> Void = { _ in }
    /// Called right before a playlist's create goes out, so quitting before
    /// the answer comes can't lose track of it.
    var playlistSending: @MainActor (String) -> Void = { _ in }
    /// Called when YouTube refused a create that went out, so it can be sent
    /// again.
    var playlistRefused: @MainActor (String) -> Void = { _ in }

    struct Result: Equatable {
        enum Outcome: Equatable {
            case finished
            /// The account changed or the transfer was cancelled.
            case stopped
            /// The session expired; signing in again lets the rest be sent.
            case signInRequired
            /// The playlist with this title was sent, but its answer was lost
            /// or couldn't be read, so YouTube may have created it. It isn't
            /// sent again.
            case playlistMayExist(title: String)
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
            let attempt = TransferAttempt()
            do {
                try await LibraryMutationActions.withAccountBoundaryTracking {
                    try await attempt.run { try await self.perform(item, attempt: attempt) }
                }
                result.sent += 1
            } catch {
                // The boundary may have turned the client's error into a
                // cancellation; what the client said still decides.
                if case let .createPlaylist(guestPlaylistId, title, _, _) = item,
                   attempt.wasSent, let clientError = attempt.clientError
                {
                    // A create that went out and got no clear refusal may
                    // exist: resending could make a second copy, so the
                    // person checks instead.
                    guard Self.wasRefused(clientError) else {
                        self.playlistCreated(guestPlaylistId)
                        result.outcome = .playlistMayExist(title: title)
                        break
                    }
                    self.playlistRefused(guestPlaylistId)
                }
                if attempt.sessionExpired, !Task.isCancelled {
                    result.outcome = .signInRequired
                    break
                }
                if error is CancellationError || Task.isCancelled || !self.isCurrent() {
                    result.outcome = .stopped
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

    /// Whether the error of a request that went out shows YouTube didn't act
    /// on it: it answered with a client error or refused the session, or no
    /// connection was made. Anything else, such as a timeout, a dropped
    /// connection, a server error, or an answer that can't be read, leaves
    /// the outcome unknown.
    static func wasRefused(_ error: any Error) -> Bool {
        switch error as? YTMusicError {
        case let .apiError(_, code):
            code.map { (400 ..< 500).contains($0) } ?? false
        case .authExpired, .notAuthenticated:
            true
        case let .networkError(underlying):
            self.madeNoConnection(underlying)
        default:
            self.madeNoConnection(error)
        }
    }

    private static func madeNoConnection(_ error: any Error) -> Bool {
        guard let urlError = error as? URLError else { return false }
        return [
            .notConnectedToInternet,
            .cannotFindHost,
            .cannotConnectToHost,
            .dnsLookupFailed,
            .secureConnectionFailed,
            .internationalRoamingOff,
            .dataNotAllowed,
        ].contains(urlError.code)
    }

    private func perform(_ item: GuestLibraryUploadItem, attempt: TransferAttempt) async throws {
        switch item {
        case let .likeSong(videoId):
            try await self.musicClient.rateSong(videoId: videoId, rating: .like)
        case let .createPlaylist(guestPlaylistId, title, description, videoIds):
            // Stop and account changes don't cut a create short: once it's
            // sent, only its response says whether the playlist exists. It
            // runs in a task of its own, which cancelling this one doesn't
            // reach, and ends within the client's request timeout.
            let client = self.musicClient
            let sending = self.playlistSending
            _ = try await Task { @MainActor in
                try await client.createPlaylist(
                    title: title,
                    description: description,
                    privacyStatus: .private,
                    videoIds: videoIds,
                    willSend: {
                        attempt.wasSent = true
                        sending(guestPlaylistId)
                    }
                )
            }.value
            // Recorded before the account check that follows the call, so a
            // Stop or account change landing now can't lose a playlist the
            // account already has.
            self.playlistCreated(guestPlaylistId)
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

// MARK: - TransferAttempt

/// What the client said about one transfer request. The library's account
/// boundary turns any error into a cancellation once a boundary begins, and
/// an expired session begins one itself, so the client's own error is kept
/// for the sender and the copier to act on.
@MainActor
final class TransferAttempt {
    private(set) var clientError: (any Error)?
    /// Whether the request went out; an error before that changed nothing.
    var wasSent = false

    var sessionExpired: Bool {
        if case .authExpired = self.clientError as? YTMusicError {
            return true
        }
        return false
    }

    func run<Value>(_ operation: @MainActor () async throws -> Value) async throws -> Value {
        do {
            return try await operation()
        } catch {
            self.clientError = error
            throw error
        }
    }
}
