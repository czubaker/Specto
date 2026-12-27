import Foundation
import Observation

// MARK: - YouTubeAskAccountScopeObservation

/// In-memory observation key for watch-page account changes. The raw scope is
/// never persisted or rendered; it only restarts the Ask bootstrap request.
struct YouTubeAskAccountScopeObservation: Hashable, Sendable {
    let authenticationGeneration: UInt64
    let hasPersonalAccount: Bool
    let accountScopeID: String?
    let isPrimaryAccount: Bool?
    let verifiedIdentitySequence: Int
}

// MARK: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable

extension YouTubeAskAccountScopeObservation: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    var description: String {
        "<redacted YouTube Ask account scope>"
    }

    var debugDescription: String {
        self.description
    }

    var customMirror: Mirror {
        Mirror(reflecting: self.description)
    }
}

// MARK: - YouTubeWatchViewModel

/// View model for the YouTube watch page (metadata + related videos).
@MainActor
@Observable
final class YouTubeWatchViewModel {
    /// Current loading state.
    private(set) var loadingState: LoadingState = .idle

    /// Watch-page companion data.
    private(set) var data: WatchNextData = .empty

    /// Watch-scoped Ask Gemini state. The child owns all of its request tasks
    /// and opaque conversation state.
    let ask: YouTubeAskViewModel

    let video: YouTubeVideo
    /// Invalidates stale in-flight loads when a newer one starts
    /// (SwiftUI restarts .task during launch/layout churn; latest wins).
    private var loadGeneration = 0
    private var lastAskAccountScope: YouTubeAskAccountScopeObservation?

    let client: any YouTubeClientProtocol
    private let logger = DiagnosticsLogger.api

    init(video: YouTubeVideo, client: any YouTubeClientProtocol) {
        self.video = video
        self.client = client
        self.ask = YouTubeAskViewModel(videoID: video.videoId, client: client)
    }

    // MARK: - Action State (optimistic)

    // Like/dislike and Watch Later live on YouTubePlayerService so the
    // player bar (inline and pop-out) owns them.

    /// Whether the user is subscribed to the channel (seeded from watch-next).
    /// Whether the account follows this video's channel, shared with the
    /// player bar's Subscribe button; what the page loaded when it names no
    /// channel to share it by.
    var isSubscribed: Bool {
        guard let channelId = self.data.channel?.channelId else { return self.loadedIsSubscribed }
        return YouTubeChannelSubscriptions.shared.isSubscribed(to: channelId) ?? self.loadedIsSubscribed
    }

    /// The subscription state the latest watch page reported.
    private var loadedIsSubscribed = false
    /// Subscription changes for the channel when the page loaded.
    private var loadedSubscriptionChangeCount = 0

    // MARK: - Comments State

    /// Loaded comments (top-level threads).
    private(set) var comments: [YouTubeComment] = []

    /// Whether comments are currently loading.
    private(set) var isLoadingComments = false

    /// Token for the next comments page.
    private var commentsContinuation: String?
    private var commentsGeneration = 0

    /// The single in-flight comments page, shared by concurrent callers so a
    /// SwiftUI watch-task restart adopts the initial request instead of
    /// cancelling it with the outer task or issuing a duplicate request.
    private var commentsLoadTask: Task<CommentsLoadOutcome, Never>?

    /// Distinguishes watch initialization from explicit comment pagination.
    /// Once the first page reaches a terminal result, repeated watch-task runs
    /// preserve loaded watch/Ask state without automatically fetching page two.
    private var didCompleteInitialCommentsLoad = false

    /// Params for posting a comment (nil = signed out / disabled).
    private(set) var createCommentParams: String?

    /// Whether a comment is currently being posted.
    private(set) var isPostingComment = false

    var canLoadMoreComments: Bool {
        self.commentsContinuation != nil
    }

    var canComment: Bool {
        self.createCommentParams != nil
    }

    /// Comments the user liked/disliked this session (display state only —
    /// undo tokens aren't tracked, so actions are one-shot).
    private(set) var likedComments: Set<String> = []
    private(set) var dislikedComments: Set<String> = []

    /// Loaded reply threads by parent comment ID.
    private(set) var repliesByComment: [String: [YouTubeComment]] = [:]

    /// Parent comments whose replies are currently loading.
    private(set) var loadingReplies: Set<String> = []

    /// Replies posted from this page, by thread, shown after the loaded
    /// replies until the account changes. YouTube's reply response isn't
    /// parsed, so these are built from what was sent; one that comes back in
    /// a later reply load is dropped from here.
    private(set) var postedReplies: [String: [YouTubeComment]] = [:]

    /// Threads with a reply being posted.
    private(set) var postingReplyThreads: Set<String> = []

    /// Loaded replies already taken for YouTube's copy of a reply posted
    /// here. Each stands in for one posted reply only.
    private var claimedServerCopies: Set<String> = []

    func confirmedPostedReplies(inThread threadID: String) -> [YouTubeComment] {
        (self.repliesByComment[threadID] ?? []).filter { self.claimedServerCopies.contains($0.id) }
    }

    func load(accountScope: YouTubeAskAccountScopeObservation? = nil) async {
        let accountScopeChanged: Bool
        if let accountScope {
            accountScopeChanged = self.lastAskAccountScope.map { $0 != accountScope } ?? false
            self.lastAskAccountScope = accountScope
        } else {
            accountScopeChanged = false
        }

        if accountScopeChanged {
            self.resetAccountScopedWatchState()
        }

        if self.loadingState == .loaded {
            await self.loadInitialCommentsIfNeeded()
            return
        }
        self.loadGeneration += 1
        let generation = self.loadGeneration
        self.ask.cancelAndDiscard()
        self.loadingState = .loading
        do {
            let page = try await self.loadWatchPageWithIdentityRetry(generation: generation)
            guard generation == self.loadGeneration else { return }
            self.data = page.data
            self.loadedIsSubscribed = page.data.isSubscribed ?? false
            self.loadedSubscriptionChangeCount = page.data.channel.map {
                YouTubeChannelSubscriptions.shared.changeCounts[$0.channelId, default: 0]
            } ?? 0
            if !page.data.collaborators.isEmpty {
                // A collaboration upload says per channel whether it's followed.
                for collaborator in page.data.collaborators {
                    YouTubeChannelSubscriptions.shared.seed(collaborator.isSubscribed, channelId: collaborator.channelId)
                }
            } else if let channelId = page.data.channel?.channelId {
                YouTubeChannelSubscriptions.shared.seed(self.loadedIsSubscribed, channelId: channelId)
            }
            self.commentsContinuation = page.data.commentsContinuation
            self.didCompleteInitialCommentsLoad = false
            self.ask.seed(page.askBootstrap)
            self.loadingState = .loaded
            await self.loadInitialCommentsIfNeeded()
        } catch {
            guard generation == self.loadGeneration else { return }
            self.ask.cancelAndDiscard()
            // A cancelled load (view went away mid-flight) is not an
            // error; reset so the next task run reloads.
            if error is CancellationError {
                self.loadingState = .idle
                return
            }
            self.logger.error("Failed to load watch-next data: \(error.localizedDescription)")
            self.loadingState = .error(LoadingError(from: error))
        }
    }

    /// Loads the comments alone, for a page that already has the video's watch data.
    func loadComments(from data: WatchNextData) async {
        self.data = data
        self.commentsContinuation = data.commentsContinuation
        self.loadingState = .loaded
        await self.loadInitialCommentsIfNeeded()
    }

    /// A scope publication can reset the shared client after a watch response
    /// parses but before its final identity fence. Retry that read-only `next`
    /// request once when the outer route task and load generation are still
    /// current. Panel materialization and suggestion submission are never retried.
    private func loadWatchPageWithIdentityRetry(
        generation: Int
    ) async throws -> YouTubeWatchPage {
        do {
            return try await self.client.getWatchPage(videoId: self.video.videoId)
        } catch is CancellationError {
            guard !Task.isCancelled, generation == self.loadGeneration else {
                throw CancellationError()
            }
            await Task.yield()
            guard !Task.isCancelled, generation == self.loadGeneration else {
                throw CancellationError()
            }
            return try await self.client.getWatchPage(videoId: self.video.videoId)
        }
    }

    /// Reloads the watch page and its comments from scratch, as a browser
    /// reload would. Playback isn't the view model's, so it carries on.
    func refresh() async {
        self.resetAccountScopedWatchState()
        await self.load()
    }

    /// Invalidates the current route load and discards all Ask state.
    func cancel() {
        self.loadGeneration += 1
        self.commentsLoadTask?.cancel()
        self.commentsLoadTask = nil
        self.commentsGeneration += 1
        self.didCompleteInitialCommentsLoad = false
        self.isLoadingComments = false
        self.isPostingComment = false
        self.commentsContinuation = nil
        self.loadingReplies = []
        self.postingReplyThreads = []
        self.ask.cancelAndDiscard()
        self.loadingState = .idle
    }

    private func resetAccountScopedWatchState() {
        self.loadGeneration += 1
        self.commentsLoadTask?.cancel()
        self.commentsLoadTask = nil
        self.commentsGeneration += 1
        self.didCompleteInitialCommentsLoad = false
        self.data = .empty
        self.ask.cancelAndDiscard()
        self.loadedIsSubscribed = false
        self.comments = []
        self.isLoadingComments = false
        self.commentsContinuation = nil
        self.createCommentParams = nil
        self.isPostingComment = false
        self.likedComments = []
        self.dislikedComments = []
        self.repliesByComment = [:]
        self.loadingReplies = []
        self.postedReplies = [:]
        self.postingReplyThreads = []
        self.claimedServerCopies = []
        self.loadingState = .idle
    }

    // MARK: - Comments

    private enum CommentsLoadOutcome {
        case completed
        case cancelled
        case unavailable
    }

    /// Loads the first comments page once for watch initialization. A restarted
    /// outer `.task` coalesces onto the stored page request, while later task
    /// runs remain no-ops after that first page reaches a terminal result.
    private func loadInitialCommentsIfNeeded() async {
        guard !self.didCompleteInitialCommentsLoad else { return }
        _ = await self.loadCommentsPage()
    }

    /// Loads the next page of comments.
    func loadMoreComments() async {
        _ = await self.loadCommentsPage()
    }

    /// Coalesces every caller for the current comments page onto one
    /// unstructured task. The task survives cancellation of an awaiting SwiftUI
    /// `.task`; only an explicit route/account reset cancels it.
    private func loadCommentsPage() async -> CommentsLoadOutcome {
        if let existing = self.commentsLoadTask {
            return await existing.value
        }
        guard let continuation = self.commentsContinuation else {
            self.didCompleteInitialCommentsLoad = true
            return .unavailable
        }

        let generation = self.commentsGeneration
        let marksInitialCompletion = !self.didCompleteInitialCommentsLoad
        let task = Task {
            await self.performCommentsLoad(
                continuation: continuation,
                generation: generation,
                marksInitialCompletion: marksInitialCompletion
            )
        }
        self.commentsLoadTask = task
        return await task.value
    }

    private func performCommentsLoad(
        continuation: String,
        generation: Int,
        marksInitialCompletion: Bool
    ) async -> CommentsLoadOutcome {
        defer {
            if generation == self.commentsGeneration {
                self.commentsLoadTask = nil
                self.isLoadingComments = false
            }
        }
        guard generation == self.commentsGeneration, !Task.isCancelled else {
            return .cancelled
        }
        self.isLoadingComments = true
        do {
            let page = try await self.client.getComments(continuation: continuation)
            guard generation == self.commentsGeneration,
                  self.commentsContinuation == continuation
            else { return .cancelled }
            let existing = Set(self.comments.map(\.id))
            self.comments.append(contentsOf: page.comments.filter { !existing.contains($0.id) })
            self.commentsContinuation = page.continuation
            if let params = page.createCommentParams {
                self.createCommentParams = params
            }
            if marksInitialCompletion {
                self.didCompleteInitialCommentsLoad = true
            }
            return .completed
        } catch {
            if error is CancellationError {
                return .cancelled
            }
            guard generation == self.commentsGeneration else { return .cancelled }
            self.logger.error("Failed to load comments: \(error.localizedDescription)")
            self.commentsContinuation = nil
            if marksInitialCompletion {
                self.didCompleteInitialCommentsLoad = true
            }
            return .completed
        }
    }

    /// Toggles a like on a comment (likes, or removes an existing like).
    func likeComment(_ comment: YouTubeComment) async {
        let isLiked = self.likedComments.contains(comment.id)
        guard let action = isLiked ? comment.unlikeAction : comment.likeAction else {
            return
        }
        let generation = self.commentsGeneration
        do {
            try await self.client.performCommentAction(action)
            guard generation == self.commentsGeneration else { return }
            if isLiked {
                self.likedComments.remove(comment.id)
            } else {
                self.likedComments.insert(comment.id)
                self.dislikedComments.remove(comment.id)
            }
        } catch {
            guard generation == self.commentsGeneration else { return }
            self.logger.error("Failed to toggle comment like: \(error.localizedDescription)")
        }
    }

    /// Toggles a dislike on a comment (dislikes, or removes an existing one).
    func dislikeComment(_ comment: YouTubeComment) async {
        let isDisliked = self.dislikedComments.contains(comment.id)
        guard let action = isDisliked ? comment.undislikeAction : comment.dislikeAction else {
            return
        }
        let generation = self.commentsGeneration
        do {
            try await self.client.performCommentAction(action)
            guard generation == self.commentsGeneration else { return }
            if isDisliked {
                self.dislikedComments.remove(comment.id)
            } else {
                self.dislikedComments.insert(comment.id)
                self.likedComments.remove(comment.id)
            }
        } catch {
            guard generation == self.commentsGeneration else { return }
            self.logger.error("Failed to toggle comment dislike: \(error.localizedDescription)")
        }
    }

    /// Loads a comment's reply thread.
    func loadReplies(for comment: YouTubeComment) async {
        guard let continuation = comment.repliesContinuation,
              self.repliesByComment[comment.id] == nil,
              !self.loadingReplies.contains(comment.id)
        else {
            return
        }

        let generation = self.commentsGeneration
        self.loadingReplies.insert(comment.id)
        defer {
            if generation == self.commentsGeneration {
                self.loadingReplies.remove(comment.id)
            }
        }
        do {
            let page = try await self.client.getComments(continuation: continuation)
            guard generation == self.commentsGeneration else { return }
            // Reply pages can echo the parent; drop it.
            let replies = page.comments.filter { $0.id != comment.id }
            self.repliesByComment[comment.id] = replies
            // A reply posted here before the thread loaded can come back in
            // it; show it once, as YouTube returned it. Each loaded copy
            // stands in for one posted reply.
            if var remaining = self.postedReplies[comment.id] {
                for reply in replies {
                    if let match = remaining.firstIndex(where: { Self.isServerCopy(reply, of: $0) }) {
                        remaining.remove(at: match)
                        self.claimedServerCopies.insert(reply.id)
                    }
                }
                self.postedReplies[comment.id] = remaining.isEmpty ? nil : remaining
            }
        } catch {
            if error is CancellationError {
                return
            }
            guard generation == self.commentsGeneration else { return }
            self.logger.error("Failed to load replies: \(error.localizedDescription)")
        }
    }

    /// Posts a reply to `comment`, the thread's top-level comment or one of
    /// its replies, and shows it under `thread`. Returns true on success.
    ///
    /// - Parameter author: the signed-in account's name and avatar, for the
    ///   reply shown until the comments reload.
    func postReply(
        text: String,
        to comment: YouTubeComment,
        inThread thread: YouTubeComment,
        author: (name: String, avatarURL: URL?)?
    ) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let params = comment.replyParams,
              !self.postingReplyThreads.contains(thread.id)
        else {
            return false
        }

        let generation = self.commentsGeneration
        // Replies already loaded can't be this one's copy from YouTube.
        let loadedBeforePosting = Set(self.repliesByComment[thread.id]?.map(\.id) ?? [])
        self.postingReplyThreads.insert(thread.id)
        defer {
            if generation == self.commentsGeneration {
                self.postingReplyThreads.remove(thread.id)
            }
        }
        do {
            try await self.client.postCommentReply(text: trimmed, createReplyParams: params)
            guard generation == self.commentsGeneration else { return false }
            let reply = YouTubeComment(
                id: "posted-\(UUID().uuidString)",
                author: author?.name ?? String(localized: "You"),
                authorAvatarURL: author?.avatarURL,
                text: trimmed,
                publishedText: nil,
                likeCountText: nil
            )
            // The thread may have loaded with YouTube's copy while this posted.
            // A copy that already stood in for an earlier posted reply doesn't
            // count again.
            let loadedWhilePosting = (self.repliesByComment[thread.id] ?? []).filter {
                !loadedBeforePosting.contains($0.id) && !self.claimedServerCopies.contains($0.id)
            }
            if let copy = loadedWhilePosting.first(where: { Self.isServerCopy($0, of: reply) }) {
                self.claimedServerCopies.insert(copy.id)
            } else {
                self.postedReplies[thread.id, default: []].append(reply)
            }
            return true
        } catch {
            guard generation == self.commentsGeneration else { return false }
            self.logger.error("Failed to post comment reply: \(error.localizedDescription)")
            return false
        }
    }

    /// Whether `loaded` is YouTube's copy of `posted`, a reply posted here:
    /// the same text by the same handle. YouTube lists replies by handle, so
    /// a reply posted without one (shown by display name, or as "You" before
    /// the account loads) matches nothing. Showing it twice beats hiding it
    /// behind someone else's reply with the same text.
    private static func isServerCopy(_ loaded: YouTubeComment, of posted: YouTubeComment) -> Bool {
        posted.author.hasPrefix("@")
            && loaded.author == posted.author
            && loaded.text.trimmingCharacters(in: .whitespacesAndNewlines) == posted.text
    }

    /// Posts a top-level comment; returns true on success.
    func postComment(text: String) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let params = self.createCommentParams, !self.isPostingComment else {
            return false
        }

        let generation = self.commentsGeneration
        self.isPostingComment = true
        defer {
            if generation == self.commentsGeneration {
                self.isPostingComment = false
            }
        }
        do {
            try await self.client.postComment(text: trimmed, createCommentParams: params)
            guard generation == self.commentsGeneration else { return false }
            return true
        } catch {
            guard generation == self.commentsGeneration else { return false }
            self.logger.error("Failed to post comment: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - Actions

    /// Subscribes/unsubscribes the channel (optimistic with rollback),
    /// through the state the player bar shares.
    func toggleSubscribed() async {
        guard let channel = self.data.channel else { return }
        await YouTubeChannelSubscriptions.shared.setSubscribed(
            !self.isSubscribed,
            channelId: channel.channelId,
            client: self.client
        )
    }

    /// The notification bell the page loaded, while the subscription is still
    /// the one it was loaded for: after unsubscribing and subscribing again
    /// YouTube starts the channel at its default level, which the page
    /// doesn't know.
    var notificationPreference: ChannelNotificationPreference? {
        guard self.isSubscribed, let channelId = self.data.channel?.channelId,
              YouTubeChannelSubscriptions.shared.changeCounts[channelId, default: 0] == self.loadedSubscriptionChangeCount
        else { return nil }
        return self.data.notificationPreference
    }

    /// The page's channel's subscription changes so far, for the view to
    /// call `reloadNotificationPreference()` when it moves.
    var subscriptionChangeCount: Int {
        guard let channelId = self.data.channel?.channelId else { return 0 }
        return YouTubeChannelSubscriptions.shared.changeCounts[channelId, default: 0]
    }

    /// Reads the bell again after the channel's subscription changed, here
    /// or anywhere else: YouTube starts a new subscription at its default
    /// level, and only a fresh watch page carries the bell, as the channel
    /// page does it. A read that fails, or that YouTube serves before it shows
    /// the subscription, is tried again a few times.
    func reloadNotificationPreference() async {
        guard let channelId = self.data.channel?.channelId else { return }
        let changeCount = YouTubeChannelSubscriptions.shared.changeCounts[channelId, default: 0]
        guard changeCount != self.loadedSubscriptionChangeCount, self.isSubscribed else { return }
        for attempt in 1 ... Self.bellReadAttempts {
            if attempt > 1 {
                do {
                    try await Task.sleep(for: self.bellReadRetryDelay)
                } catch {
                    return
                }
            }
            do {
                let fresh = try await self.client.getWatchNext(videoId: self.video.videoId)
                guard !Task.isCancelled, fresh.channel?.channelId == channelId,
                      changeCount == YouTubeChannelSubscriptions.shared.changeCounts[channelId, default: 0]
                else { return }
                // A page that doesn't show the subscription yet is stale.
                guard fresh.isSubscribed == true || fresh.notificationPreference != nil else { continue }
                self.data.notificationPreference = fresh.notificationPreference
                self.loadedIsSubscribed = true
                self.loadedSubscriptionChangeCount = changeCount
                return
            } catch {
                guard !(error is CancellationError), !Task.isCancelled else { return }
                self.logger.error("Failed to read a channel's notification bell: \(error.localizedDescription)")
            }
        }
    }

    private static let bellReadAttempts = 3
    /// The pause before reading the bell again; tests shorten it.
    var bellReadRetryDelay = Duration.milliseconds(1500)

    /// Picks a notification bell option: shown at once, rolled back if
    /// YouTube refuses it.
    func setNotificationPreference(_ option: ChannelNotificationPreference.Option) async {
        guard let previous = self.data.notificationPreference, previous.current?.id != option.id else { return }
        self.data.notificationPreference = previous.selecting(option)
        do {
            try await self.client.modifyNotificationPreference(params: option.params)
        } catch {
            if self.data.notificationPreference == previous.selecting(option) {
                self.data.notificationPreference = previous
            }
            DiagnosticsLogger.api.error("Failed to change a channel's notification preference: \(error.localizedDescription)")
        }
    }
}
