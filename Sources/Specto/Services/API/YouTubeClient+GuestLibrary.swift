import Foundation

// MARK: - YouTubeClient + GuestLibrary

/// While the Guest is active, YouTube's account methods answer from
/// `GuestLibrary` on this Mac instead of the server (ADR-0069). Public methods
/// still go to YouTube without cookies, so the screens get the same models.
extension YouTubeClient {
    /// YouTube's fixed liked-videos and Watch Later playlists.
    static let likedVideosPlaylistId = "LL"
    static let watchLaterPlaylistId = "WL"

    // MARK: - Reads

    func guestVideoState(videoId: String) -> GuestVideoState? {
        guard self.usesGuestLibrary else { return nil }
        return GuestVideoState(
            rating: self.guestLibrary.youTubeRating(videoId: videoId),
            isInWatchLater: self.guestLibrary.isInWatchLater(videoId: videoId),
            resumePosition: self.guestLibrary.resumePosition(videoId: videoId)
        )
    }

    /// Liked videos, Watch Later, or a local playlist; nil for any other ID,
    /// which the server answers.
    func guestPlaylistDetail(playlistId: String) throws -> YouTubePlaylistDetail? {
        let id = GuestLibrary.barePlaylistId(playlistId)
        switch id {
        case Self.likedVideosPlaylistId:
            let videos = self.guestLibrary.likedVideos
            self.guestRepairVideoPlaceholders(videos)
            return Self.guestDetail(id: id, title: String(localized: "Liked Videos"), videos: videos)
        case Self.watchLaterPlaylistId:
            let videos = self.guestLibrary.watchLaterVideos
            self.guestRepairVideoPlaceholders(videos)
            return Self.guestDetail(id: id, title: String(localized: "Watch Later"), videos: videos)
        default:
            guard GuestPlaylistID.isLocal(id) else { return nil }
            guard let playlist = self.guestLibrary.videoPlaylist(id: id) else {
                throw YTMusicError.apiError(message: "Playlist not found", code: 404)
            }
            let percents = self.guestLibrary.watchedPercents
            let videos = playlist.entries.map { $0.video.video(watchedPercent: percents[$0.video.videoId]) }
            self.guestRepairVideoPlaceholders(videos)
            return Self.guestDetail(id: playlist.id, title: playlist.title, videos: videos)
        }
    }

    func guestUserPlaylists() -> [YouTubePlaylist] {
        let own = self.guestLibrary.videoPlaylists.map { playlist in
            YouTubePlaylist(
                playlistId: playlist.id,
                title: playlist.title,
                thumbnailURL: playlist.entries.first?.video.thumbnailURL,
                firstVideoId: playlist.entries.first?.video.videoId
            )
        }
        return own + self.guestLibrary.savedVideoPlaylists
    }

    func guestHistoryFeed() -> YouTubeFeed {
        let videos = self.guestLibrary.watchEntries.map { $0.video.video(watchedPercent: $0.watchedPercent) }
        self.guestRepairVideoPlaceholders(videos)
        return YouTubeFeed(videos: videos.filter { !$0.isShort }, shorts: videos.filter(\.isShort), continuation: nil)
    }

    func guestAddToPlaylistOptions(videoId: String) -> AddToPlaylistMenu {
        let watchLater = AddToPlaylistOption(
            playlistId: Self.watchLaterPlaylistId,
            title: String(localized: "Watch Later"),
            subtitle: nil,
            thumbnailURL: nil,
            isSelected: self.guestLibrary.isInWatchLater(videoId: videoId),
            privacyStatus: .private
        )
        let own = self.guestLibrary.videoPlaylists.map { playlist in
            AddToPlaylistOption(
                playlistId: playlist.id,
                title: playlist.title,
                subtitle: nil,
                thumbnailURL: playlist.entries.first?.video.thumbnailURL,
                isSelected: playlist.entries.contains { $0.video.videoId == videoId },
                privacyStatus: .private
            )
        }
        // YouTube playlists aren't created in the app for any account yet.
        return AddToPlaylistMenu(title: nil, options: [watchLater] + own, canCreatePlaylist: false)
    }

    /// Applies the Guest's subscriptions to a watch page, which the watch view
    /// and channel pages read, and remembers what it shows.
    func guestAnnotated(_ page: YouTubeWatchPage, videoId: String) -> YouTubeWatchPage {
        var data = page.data
        if let channel = data.channel {
            self.guestLibrary.rememberChannel(channel)
            data.isSubscribed = self.guestLibrary.isSubscribed(channelId: channel.channelId)
            // A card's copy stays; one without a channel, such as a link's,
            // gets the page's.
            if let title = data.videoTitle, !title.isEmpty,
               self.guestLibrary.videoHint(videoId: videoId)?.channelName == nil
            {
                self.guestLibrary.rememberVideo(YouTubeVideo(
                    videoId: videoId,
                    title: title,
                    channelName: channel.name,
                    channelId: channel.channelId,
                    thumbnailURL: GuestVideo.thumbnailURL(videoId: videoId)
                ))
            }
        }
        self.guestLibrary.rememberVideos(data.related)
        return YouTubeWatchPage(data: data, askBootstrap: page.askBootstrap)
    }

    /// Applies what the Guest library knows to a playlist page the server described.
    func guestAnnotated(_ detail: YouTubePlaylistDetail) -> YouTubePlaylistDetail {
        self.guestLibrary.rememberVideoPlaylist(detail.playlist)
        self.guestLibrary.rememberVideos(detail.videos)
        var detail = detail
        detail.isSavedToLibrary = self.guestLibrary.isSaved(videoPlaylistId: detail.playlist.playlistId)
        return detail
    }

    // MARK: - Mutations

    func guestRateVideo(videoId: String, rating: YouTubeRating) async throws {
        try self.guestRequireWritableYouTubeLibrary()
        let video = await self.guestVideoMetadata(videoId: videoId)
        // A cancelled rating must not land after the one that replaced it.
        try Task.checkCancellation()
        self.guestLibrary.setYouTubeRating(rating, video: video)
    }

    func guestSetSubscribed(_ subscribed: Bool, channelId: String) async throws {
        try self.guestRequireWritableYouTubeLibrary()
        guard subscribed else {
            self.guestLibrary.unsubscribe(channelId: channelId)
            return
        }
        if let channel = self.guestLibrary.channelHint(channelId: channelId) {
            self.guestLibrary.subscribe(channel: channel)
            return
        }
        // Nothing seen yet: ask the server, without signing in.
        let detail = try await self.getChannel(channelId: channelId)
        try Task.checkCancellation()
        self.guestLibrary.subscribe(channel: detail.channel)
    }

    func guestAddToWatchLater(videoId: String) async throws {
        try self.guestRequireWritableYouTubeLibrary()
        let video = await self.guestVideoMetadata(videoId: videoId)
        try Task.checkCancellation()
        self.guestLibrary.addToWatchLater(video)
    }

    func guestRemoveFromWatchLater(videoId: String) throws {
        try self.guestRequireWritableYouTubeLibrary()
        self.guestLibrary.removeFromWatchLater(videoId: videoId)
    }

    func guestAddToPlaylist(videoId: String, playlistId: String) async throws {
        let id = GuestLibrary.barePlaylistId(playlistId)
        if id == Self.watchLaterPlaylistId {
            try await self.guestAddToWatchLater(videoId: videoId)
            return
        }
        try self.guestRequireWritableYouTubeLibrary()
        guard self.guestLibrary.videoPlaylist(id: id) != nil else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
        let video = await self.guestVideoMetadata(videoId: videoId)
        try Task.checkCancellation()
        // The playlist may have been deleted while the metadata loaded.
        guard self.guestLibrary.addVideo(video, toVideoPlaylist: id) else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
    }

    func guestRemoveFromPlaylist(videoId: String, playlistId: String) throws {
        let id = GuestLibrary.barePlaylistId(playlistId)
        if id == Self.watchLaterPlaylistId {
            try self.guestRemoveFromWatchLater(videoId: videoId)
            return
        }
        try self.guestRequireWritableYouTubeLibrary()
        guard self.guestLibrary.removeVideo(videoId: videoId, fromVideoPlaylist: id) else {
            throw YTMusicError.apiError(message: "Video not found in playlist", code: 404)
        }
    }

    func guestSetPlaylistSaved(_ saved: Bool, playlistId: String) async throws {
        try self.guestRequireWritableYouTubeLibrary()
        guard saved else {
            self.guestLibrary.removeSavedVideoPlaylist(id: playlistId)
            return
        }
        if let playlist = self.guestLibrary.videoPlaylistHint(id: playlistId) {
            self.guestLibrary.saveVideoPlaylist(playlist)
            return
        }
        let detail = try await self.getPlaylist(playlistId: playlistId)
        try Task.checkCancellation()
        self.guestLibrary.saveVideoPlaylist(detail.playlist)
    }

    /// Refuses a change the library file can't take, so the caller reports a
    /// failure instead of a change that is gone at the next launch.
    private func guestRequireWritableYouTubeLibrary() throws {
        guard self.guestLibrary.canChangeLibrary else {
            throw YTMusicError.apiError(message: "The Guest library on this Mac is read-only", code: nil)
        }
    }

    // MARK: - Metadata

    /// The video's title and artwork: from what the app already showed, else
    /// from the public `next` endpoint, else a placeholder filled in later.
    func guestVideoMetadata(videoId: String) async -> GuestVideo {
        if let hint = self.guestLibrary.videoHint(videoId: videoId) {
            return hint
        }
        let watchNext = try? await self.getWatchNext(videoId: videoId)
        // A page fetched meanwhile may have shown the video in more detail.
        if let hint = self.guestLibrary.videoHint(videoId: videoId) {
            return hint
        }
        guard let watchNext, let title = watchNext.videoTitle, !title.isEmpty else {
            return .placeholder(videoId: videoId)
        }
        let video = YouTubeVideo(
            videoId: videoId,
            title: title,
            channelName: watchNext.channel?.name,
            channelId: watchNext.channel?.channelId,
            thumbnailURL: GuestVideo.thumbnailURL(videoId: videoId)
        )
        self.guestLibrary.rememberVideo(video)
        return GuestVideo(video)
    }

    /// Placeholders get another try whenever a list that shows them is read,
    /// a few at a time. One whose lookup failed waits for the next launch, so
    /// the ones after it get their turn.
    private func guestRepairVideoPlaceholders(_ videos: [YouTubeVideo]) {
        let library = self.guestLibrary
        var claimed: [String] = []
        for video in videos where GuestVideo(video).isPlaceholder && claimed.count < Self.guestVideoRepairBatchLimit {
            guard !library.videoRepairsFailed.contains(video.videoId),
                  library.videoRepairsInFlight.insert(video.videoId).inserted
            else { continue }
            claimed.append(video.videoId)
        }
        guard !claimed.isEmpty else { return }
        Task { [weak self] in
            for videoId in claimed {
                // Stops once the Guest leaves: a later lookup would go out
                // under the account that signed in.
                if let self, self.usesGuestLibrary {
                    let video = await self.guestVideoMetadata(videoId: videoId)
                    if video.isPlaceholder {
                        library.videoRepairsFailed.insert(videoId)
                    } else {
                        library.fillInVideoMetadata(video)
                    }
                }
                library.videoRepairsInFlight.remove(videoId)
            }
        }
    }

    private static let guestVideoRepairBatchLimit = 25

    /// A playlist kept on this Mac belongs to the Guest. Its ID never goes to
    /// YouTube, even when something kept it past signing in.
    static func rejectGuestOnlyPlaylist(_ playlistId: String) throws {
        guard !GuestPlaylistID.isLocal(GuestLibrary.barePlaylistId(playlistId)) else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
    }

    // MARK: - Helpers

    private static func guestDetail(id: String, title: String, videos: [YouTubeVideo]) -> YouTubePlaylistDetail {
        YouTubePlaylistDetail(
            playlist: YouTubePlaylist(
                playlistId: id,
                title: title,
                thumbnailURL: videos.first?.thumbnailURL,
                firstVideoId: videos.first?.videoId
            ),
            videos: videos
        )
    }
}

extension GuestVideo {
    /// YouTube's thumbnail for any video, for metadata that came without one.
    static func thumbnailURL(videoId: String) -> URL? {
        URL(string: "https://i.ytimg.com/vi/\(videoId)/mqdefault.jpg")
    }
}
