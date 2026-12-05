import Foundation

// MARK: - YouTubeClient + GuestFeeds

/// The Guest's own feeds (ADR-0071): its subscriptions feed, the inbox of
/// new uploads, and the "New From Subscriptions" Home rail, all built on this
/// Mac from the public uploads feeds of the channels it subscribes to.
extension YouTubeClient {
    /// The id of the Guest's subscriptions rail on YouTube Home.
    static let guestSubscriptionsRailID = "guest-own-subscriptions"
    /// How many videos the Home rail shows.
    static let guestSubscriptionsRailCap = 20
    /// How far back the Guest's inbox goes, and how many entries it lists.
    static let guestNotificationsWindow: TimeInterval = 7 * 24 * 60 * 60
    static let guestNotificationsCap = 30
    /// The prefix of a Guest inbox entry's id, which is otherwise the video's.
    static let guestNotificationIDPrefix = "guest-upload-"

    /// A channel's latest uploads from its public feed, newest first. Goes
    /// out without cookies, whoever is signed in.
    func getChannelUploads(channelId: String) async throws -> [YouTubeChannelUpload] {
        guard ChannelUploadsFeedParser.isChannelID(channelId) else {
            throw YTMusicError.invalidInput("Not a channel ID")
        }
        var components = URLComponents(string: "\(Self.origin)/feeds/videos.xml")
        components?.queryItems = [URLQueryItem(name: "channel_id", value: channelId)]
        guard let url = components?.url else {
            throw YTMusicError.invalidInput("Not a channel ID")
        }
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        request.httpShouldHandleCookies = false
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let (data, response) = try await self.channelFeedSession.data(for: request)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
            throw YTMusicError.apiError(
                message: "Channel feed request failed",
                code: (response as? HTTPURLResponse)?.statusCode
            )
        }
        guard let uploads = ChannelUploadsFeedParser.uploads(from: data) else {
            throw YTMusicError.parseError(message: "Unexpected channel feed")
        }
        return uploads
    }

    // MARK: - Guest feeds

    /// The Subscriptions page for the Guest: its channels' uploads, newest
    /// first, with Shorts apart as in an account's feed.
    func guestSubscriptionsFeed() async throws -> YouTubeFeed {
        let videos = try await self.guestSubscriptionVideos(forceRefresh: false)
        return YouTubeFeed(
            videos: videos.filter { !$0.isShort },
            shorts: videos.filter(\.isShort),
            continuation: nil
        )
    }

    /// The Guest's inbox: uploads from its channels in the last seven days,
    /// newest first.
    func guestNotifications() async throws -> [YouTubeNotification] {
        let now = Date()
        let uploads = try await self.guestSubscriptionUploads(forceRefresh: false)
        let recent = uploads
            .filter { now.timeIntervalSince($0.publishedAt) <= Self.guestNotificationsWindow }
            .prefix(Self.guestNotificationsCap)
        return self.guestVideos(from: Array(recent), now: now).map { video in
            YouTubeNotification(
                id: Self.guestNotificationIDPrefix + video.videoId,
                message: video.channelName.map {
                    String(localized: "\($0) uploaded: \(video.title)", comment: "A Guest inbox entry: channel name, then video title")
                } ?? video.title,
                sentTimeText: video.publishedText,
                thumbnailURL: video.thumbnailURL,
                video: video,
                isRead: false
            )
        }
    }

    /// The "New From Subscriptions" rail for the Guest's YouTube Home: its
    /// channels' newest videos, Shorts left out. Nil for a Google account,
    /// and when the Guest has no subscriptions or the feeds have nothing.
    func getGuestSubscriptionsRail(forceRefresh: Bool) async -> YouTubeHomeSection? {
        guard self.usesGuestLibrary, !self.guestLibrary.channels.isEmpty,
              let uploads = try? await self.guestSubscriptionUploads(forceRefresh: forceRefresh)
        else { return nil }
        let newest = uploads.filter { !$0.video.isShort }.prefix(Self.guestSubscriptionsRailCap)
        let videos = self.guestVideos(from: Array(newest), now: Date())
        guard !videos.isEmpty else { return nil }
        return YouTubeHomeSection(
            id: Self.guestSubscriptionsRailID,
            title: String(localized: "New From Subscriptions"),
            videos: videos,
            kind: .shelf
        )
    }

    // MARK: - Private

    private func guestSubscriptionVideos(forceRefresh: Bool) async throws -> [YouTubeVideo] {
        let uploads = try await self.guestSubscriptionUploads(forceRefresh: forceRefresh)
        return self.guestVideos(from: uploads, now: Date())
    }

    private func guestSubscriptionUploads(forceRefresh: Bool) async throws -> [YouTubeChannelUpload] {
        let channelIDs = self.guestSubscribedChannelIDs
        let uploads = try await self.guestSubscriptionFeed.uploads(channelIDs: channelIDs, forceRefresh: forceRefresh)
        // Someone may have signed in while the feeds loaded.
        guard self.usesGuestLibrary else { throw CancellationError() }
        // The Guest may have left a channel while the feeds loaded: keep only
        // the channels it subscribes to now.
        let current = self.guestSubscribedChannelIDs
        guard current != channelIDs else { return uploads }
        return self.guestSubscriptionFeed.cachedUploads(channelIDs: current)
    }

    /// The Guest's channels that have a feed: an ID that isn't a channel's has
    /// none to ask for.
    private var guestSubscribedChannelIDs: [String] {
        self.guestLibrary.channels.map(\.channelId).filter(ChannelUploadsFeedParser.isChannelID)
    }

    /// The uploads as videos, dated in the app's language and with how much
    /// of each the Guest watched.
    private func guestVideos(from uploads: [YouTubeChannelUpload], now: Date) -> [YouTubeVideo] {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = SettingsManager.shared.contentLanguage.locale
        formatter.unitsStyle = .full
        let percents = self.guestLibrary.watchedPercents
        let videos = uploads.map { upload in
            let video = upload.video
            return YouTubeVideo(
                videoId: video.videoId,
                title: video.title,
                channelName: video.channelName,
                channelId: video.channelId,
                publishedText: formatter.localizedString(for: min(upload.publishedAt, now), relativeTo: now),
                thumbnailURL: video.thumbnailURL,
                isShort: video.isShort,
                watchedPercent: percents[video.videoId]
            )
        }
        self.guestLibrary.rememberVideos(videos)
        return videos
    }
}
