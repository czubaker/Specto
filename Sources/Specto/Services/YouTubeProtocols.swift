import Foundation

// MARK: - YouTubeClientProtocol

/// Protocol for the regular YouTube (video) API client.
///
/// Parallel to `YTMusicClientProtocol` but mapped to YouTube's content
/// model (videos, channels, subscriptions) rather than YouTube Music's
/// (songs, albums, artists). Enables dependency injection and mocking.
@MainActor
protocol YouTubeClientProtocol: Sendable {
    /// Clears client-held pagination/session state when auth/account mode changes.
    func resetSessionStateForAccountSwitch()

    /// Forgets the responses kept for reuse, so the next request for a page asks YouTube
    /// again. Refresh calls it: a page reloaded from a kept response shows the same list.
    func forgetCachedResponses()

    // MARK: Home feed

    /// Fetches the recommended home feed (`FEwhat_to_watch`).
    func getHomeFeed() async throws -> YouTubeFeed

    /// Fetches the home feed, its filter chips, and its titled shelves from a
    /// single `FEwhat_to_watch` request, parsed off the main actor. Preferred
    /// over calling `getHomeFeed`/`getHomeChips`/`getHomeShelves` separately:
    /// the ~2 MB response is fetched and walked once instead of three times.
    /// A forced refresh bypasses and replaces the scoped Home cache.
    func getHomeBundle(forceRefresh: Bool) async throws -> YouTubeHomeBundle

    /// Fetches the next page of the home feed, or `nil` when exhausted.
    func getHomeFeedContinuation() async throws -> YouTubeFeed?

    /// Whether more home feed pages are available.
    var hasMoreHomeFeed: Bool { get }

    /// Fetches the personalized filter-chip topics from the home feed
    /// (Gaming, Music, AI, …), each browsable into a topic-filtered rail.
    func getHomeChips() async throws -> [YouTubeHomeChip]

    /// Fetches the titled shelves the home response itself returns (e.g.
    /// "Breaking news"), preserving each shelf's title and videos.
    func getHomeShelves() async throws -> [YouTubeHomeSection]

    /// Browses a home filter chip's continuation token into a personalized,
    /// topic-filtered feed for a home rail.
    func getHomeTopicFeed(continuation: String, forceRefresh: Bool) async throws -> YouTubeFeed

    // MARK: Search

    /// Searches YouTube with an optional result-kind filter.
    /// Searches; `filterParams`, from a `YouTubeSearchFilterGroup` option,
    /// take the place of the result kind's params when set.
    func search(query: String, filter: YouTubeSearchFilter, filterParams: String?) async throws -> YouTubeSearchResponse

    /// Fetches the next page of the current search, or `nil` when exhausted.
    func getSearchContinuation() async throws -> YouTubeSearchResponse?

    /// Fetches the next page for an explicit search continuation token.
    func getSearchContinuation(continuation: String) async throws -> YouTubeSearchResponse?

    // MARK: Watch

    /// Fetches watch-page companion data (metadata + related videos).
    func getWatchNext(videoId: String) async throws -> WatchNextData

    /// Fetches normal watch data and an optional Ask Gemini bootstrap from one
    /// shared `next` response.
    func getWatchPage(videoId: String) async throws -> YouTubeWatchPage

    /// Lazily materializes an Ask panel, or promotes direct bootstrap chips into
    /// a conversation without generating an answer.
    func loadAskConversation(
        from bootstrap: YouTubeAskBootstrap
    ) async throws -> YouTubeAskConversation

    /// Submits exactly one server-issued suggestion in the current conversation.
    func continueAskConversation(
        _ conversation: YouTubeAskConversation,
        selecting suggestionID: YouTubeAskSuggestion.ID
    ) async throws -> YouTubeAskConversation

    /// Submits one validated free-text prompt using the current watch-scoped
    /// server command. A validated composer command may be reused only after
    /// each successful response advances the bound conversation revision.
    func continueAskConversation(
        _ conversation: YouTubeAskConversation,
        submitting userInputText: String,
        playerOffsetMilliseconds: Int64
    ) async throws -> YouTubeAskConversation

    /// Fetches a page of comments by continuation token.
    func getComments(continuation: String) async throws -> YouTubeCommentsPage

    /// Posts a top-level comment.
    func postComment(text: String, createCommentParams: String) async throws

    /// Posts a reply to a comment.
    func postCommentReply(text: String, createReplyParams: String) async throws

    /// Performs a comment toolbar action (like/dislike) by action token.
    func performCommentAction(_ action: String) async throws

    // MARK: Browse

    /// Fetches a channel page by `UC…` channel ID.
    func getChannel(channelId: String) async throws -> YouTubeChannelDetail

    /// Fetches the first page of one of a channel's tabs (Videos, Shorts,
    /// Live, Playlists), by the tab's params.
    func getChannelTab(channelId: String, params: String) async throws -> YouTubeChannelTabPage

    /// Fetches a channel tab's next page, or the tab reloaded in another sort.
    func getChannelTabContinuation(_ continuation: String) async throws -> YouTubeChannelTabPage

    /// Fetches a channel's About panel (the whole description, its links and
    /// stats) by the header's `aboutContinuation`.
    func getChannelAbout(continuation: String) async throws -> YouTubeChannelAbout

    /// Fetches a playlist page by playlist ID (without the `VL` prefix).
    func getPlaylist(playlistId: String) async throws -> YouTubePlaylistDetail

    /// Saves someone's playlist to the library, or removes it, the way the
    /// playlist page's Save button does (`like/like` on the playlist).
    func setPlaylistSaved(_ saved: Bool, playlistId: String) async throws

    /// Fetches a public destination feed (Gaming, News, …) for Explore.
    func getDestinationFeed(_ destination: YouTubeDestination) async throws -> YouTubeFeed

    /// Fetches Shorts for the dedicated Shorts surface.
    func getShorts() async throws -> [YouTubeVideo]

    /// Fetches the next page of any public browse feed by continuation token.
    func getFeedContinuation(continuation: String) async throws -> YouTubeFeed

    /// Fetches the next page of an account-scoped browse feed by continuation token.
    func getPrivateFeedContinuation(continuation: String) async throws -> YouTubeFeed

    // MARK: Subscriptions & Library

    /// Fetches the subscriptions feed (`FEsubscriptions`), or for the Guest
    /// its channels' latest uploads (ADR-0071).
    func getSubscriptionsFeed() async throws -> YouTubeFeed

    /// The Guest's "New From Subscriptions" Home rail (ADR-0071); nil for a
    /// Google account, and when the Guest's channels have nothing new.
    func getGuestSubscriptionsRail(forceRefresh: Bool) async -> YouTubeHomeSection?

    /// Whether account methods answer from the Guest's library on this Mac.
    var usesGuestLibrary: Bool { get }

    /// Fetches the signed-in user's subscribed channels (from `guide`).
    func getSubscribedChannels() async throws -> [YouTubeChannel]

    /// Fetches watch history (`FEhistory`). Pass `forceRefresh: true` to bypass
    /// the cached response — used to rebuild Continue Watching right after a
    /// video is watched, where the warm 2 min entry would re-serve the
    /// pre-watch resume percent.
    func getHistory(forceRefresh: Bool) async throws -> YouTubeFeed

    /// Fetches the signed-in user's playlists.
    func getUserPlaylists() async throws -> [YouTubePlaylist]

    // MARK: Actions

    /// Rates a video (like / dislike / remove rating).
    func rateVideo(videoId: String, rating: YouTubeRating) async throws

    /// Subscribes to or unsubscribes from a channel.
    func setSubscribed(_ subscribed: Bool, channelId: String) async throws

    /// Sets a subscribed channel's notification bell, with the `params` of
    /// one of its `ChannelNotificationPreference` options.
    func modifyNotificationPreference(params: String) async throws

    /// A video's caption tracks.
    func getTranscriptTracks(videoId: String) async throws -> [YouTubeTranscriptTrack]

    /// A caption track's text as one paragraph.
    func getTranscript(_ track: YouTubeTranscriptTrack) async throws -> String

    /// The account's notification inbox: the entries that open a video. For
    /// the Guest, its channels' uploads from the last seven days (ADR-0071).
    func getNotifications() async throws -> [YouTubeNotification]

    /// One poll of a live stream's chat.
    func getLiveChat(continuation: String) async throws -> YouTubeLiveChatPage

    /// Posts to a live chat, with the `sendParams` of a chat page.
    func sendLiveChatMessage(text: String, params: String) async throws

    /// Adds a video to Watch Later.
    func addToWatchLater(videoId: String) async throws

    /// Removes a video from Watch Later.
    func removeFromWatchLater(videoId: String) async throws

    /// The signed-in user's playlists a video can be saved to (Watch Later
    /// first), each marked when it already holds the video.
    func getAddToPlaylistOptions(videoId: String) async throws -> AddToPlaylistMenu

    /// Adds a video to one of the user's playlists.
    func addToPlaylist(videoId: String, playlistId: String) async throws

    /// Removes a video (every copy of it) from one of the user's playlists.
    func removeFromPlaylist(videoId: String, playlistId: String) async throws

    // MARK: Recommendation feedback

    /// Sends a token from a video's overflow menu ("Not interested",
    /// "Don't recommend channel") to the `feedback` endpoint. The matching
    /// undo token goes through the same call.
    func sendFeedback(token: String) async throws

    // MARK: Search history

    /// The signed-in primary account's YouTube search history, most recent
    /// first. Empty when signed out or while a brand account is active.
    func getSearchHistory() async throws -> [String]

    /// Removes one query from the signed-in account's YouTube search history.
    func removeSearchHistoryEntry(query: String) async throws

    /// What the Guest's library knows about a video (ADR-0069).
    func guestVideoState(videoId: String) -> GuestVideoState?

    // MARK: Watch reports

    /// Tells YouTube that the signed-in account began to watch a video, the way YouTube's own
    /// player does: the video is in the account's watch history from then on. For a video that
    /// plays where the account's cookies are not (ADR-0080). Returns what `finishWatchReport`
    /// needs, or `nil` where nothing was reported: a brand account is active, or YouTube's
    /// answer names no address for it.
    func beginWatchReport(videoId: String) async throws -> YouTubeWatchReport?

    /// Tells YouTube that the video of a report that was begun was watched from its start for
    /// `seconds`.
    func finishWatchReport(_ report: YouTubeWatchReport, seconds: Double) async throws
}

// MARK: - YouTubeClientProtocol Convenience

extension YouTubeClientProtocol {
    /// A client that keeps no responses has none to forget.
    func forgetCachedResponses() {}

    func search(query: String, filter: YouTubeSearchFilter) async throws -> YouTubeSearchResponse {
        try await self.search(query: query, filter: filter, filterParams: nil)
    }

    /// Fetches watch history using the cache (the default for normal loads).
    func getHistory() async throws -> YouTubeFeed {
        try await self.getHistory(forceRefresh: false)
    }

    /// What the Guest's library knows about a video; nil for a Google account,
    /// whose state the watch page reports.
    func guestVideoState(videoId _: String) -> GuestVideoState? {
        nil
    }

    func getGuestSubscriptionsRail(forceRefresh _: Bool) async -> YouTubeHomeSection? {
        nil
    }

    var usesGuestLibrary: Bool {
        false
    }

    /// A client that reports nothing: the stand-ins for tests and previews.
    func beginWatchReport(videoId _: String) async throws -> YouTubeWatchReport? {
        nil
    }

    func finishWatchReport(_: YouTubeWatchReport, seconds _: Double) async throws {}
}

// MARK: - GuestVideoState

/// A video's state as the Guest's library has it.
struct GuestVideoState: Equatable {
    let rating: YouTubeRating
    let isInWatchLater: Bool
    /// Where the Guest left the video partway, or nil to start over.
    let resumePosition: Double?
}
