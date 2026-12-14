import SwiftUI

// MARK: - CommentsTeaser

/// The first comment, in a card that opens all of them.
struct CommentsTeaser: View {
    let viewModel: YouTubeWatchViewModel
    let open: () -> Void

    var body: some View {
        Button(action: self.open) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(String(localized: "Comments"))
                        .font(.headline)
                    Spacer()
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if let first = self.viewModel.comments.first {
                    HStack(alignment: .top, spacing: 10) {
                        ChannelAvatar(url: first.authorAvatarURL, size: 26)
                        Text(first.text)
                            .font(.subheadline)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                            .foregroundStyle(.secondary)
                    }
                } else if self.viewModel.isLoadingComments {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
        // The first page of comments loads when the card scrolls into reach.
        .task(id: self.viewModel.data.commentsContinuation) {
            if self.viewModel.comments.isEmpty, self.viewModel.canLoadMoreComments {
                await self.viewModel.loadMoreComments()
            }
        }
    }
}

// MARK: - CommentReplyTarget

/// The comment a reply is being written to, and the thread it stands in.
struct CommentReplyTarget: Equatable {
    let comment: YouTubeComment
    let thread: YouTubeComment
}

// MARK: - CommentsSheet

/// All the comments, over the lower half of the page while the video goes on above. The field
/// under them writes a comment, or a reply to the comment whose Reply was tapped.
struct CommentsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService

    let viewModel: YouTubeWatchViewModel

    @State private var draft = ""
    /// The comment the field replies to. None: the field writes a comment of its own.
    @State private var replyTarget: CommentReplyTarget?
    @FocusState private var isFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                WatchComments(
                    viewModel: self.viewModel,
                    showsTitle: false,
                    beforeNavigating: { self.dismiss() },
                    reply: self.reply
                )
                .padding(16)
            }
            .overlay(alignment: .top) {
                // Near the top: the sheet opens half high, and its middle is below that.
                self.standIn
                    .padding(.top, 64)
            }
            .navigationTitle(String(localized: "Comments"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.dismiss()
                    }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if self.viewModel.canComment || self.replyTarget != nil {
                    self.composer
                }
            }
        }
    }

    /// What stands where the comments would while there are none: the wait for the video's
    /// page, which says where they start, and then that nobody wrote one.
    @ViewBuilder
    private var standIn: some View {
        if self.viewModel.comments.isEmpty, !self.viewModel.isLoadingComments, !self.viewModel.canLoadMoreComments {
            switch self.viewModel.loadingState {
            case .idle, .loading:
                ProgressView()
                    .controlSize(.large)
            case .loaded, .loadingMore:
                Text(String(localized: "No comments yet."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            case .error:
                EmptyView()
            }
        }
    }

    /// Reply, for an account: a guest has nothing to write with.
    private var reply: ((YouTubeComment, YouTubeComment) -> Void)? {
        guard self.authService.hasPersonalAccount else { return nil }
        return { comment, thread in
            self.startReply(to: comment, in: thread)
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let target = self.replyTarget {
                self.replyNote(target)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            HStack(spacing: 10) {
                TextField(
                    self.replyTarget == nil ? String(localized: "Add a comment…") : String(localized: "Add a reply…"),
                    text: self.$draft,
                    axis: .vertical
                )
                .lineLimit(1 ... 4)
                .focused(self.$isFocused)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .glassEffect(.regular, in: .rect(cornerRadius: 20))
                Button {
                    self.post()
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.headline)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.glassProminent)
                .buttonBorderShape(.circle)
                .disabled(!self.canPost)
                .accessibilityLabel(self.replyTarget == nil ? String(localized: "Comment") : String(localized: "Post reply"))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .animation(.snappy(duration: 0.25), value: self.replyTarget)
    }

    /// Whom the field replies to, with the way back to a comment of one's own.
    private func replyNote(_ target: CommentReplyTarget) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "arrowshape.turn.up.left.fill")
                .accessibilityHidden(true)
            Text(target.comment.author)
                .lineLimit(1)
            Spacer(minLength: 8)
            Button {
                self.cancelReply()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.body)
                    .frame(width: 32, height: 28)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            // A reply on its way stays a reply: turned into a comment of one's own now, its
            // text could be sent a second time.
            .disabled(self.isPostingReply)
            .accessibilityLabel(String(localized: "Cancel"))
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        .padding(.leading, 14)
    }

    /// Whether the reply the field holds is on its way to YouTube.
    private var isPostingReply: Bool {
        self.replyTarget.map { self.viewModel.postingReplyThreads.contains($0.thread.id) } ?? false
    }

    private var canPost: Bool {
        if let target = self.replyTarget {
            return CommentReplyDraft.canPost(self.draft, replyingTo: target.comment) && !self.isPostingReply
        }
        return !self.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !self.viewModel.isPostingComment
    }

    /// Turns the field to a reply to `comment`. What was typed is kept, behind YouTube's mention
    /// of the one replied to where the comment is itself a reply.
    private func startReply(to comment: YouTubeComment, in thread: YouTubeComment) {
        // The field stays as it is while what it holds is on its way.
        guard !self.isPostingReply, !self.viewModel.isPostingComment else { return }
        HapticService.toggle()
        self.draft = CommentReplyDraft.moving(self.draft, from: self.replyTarget?.comment, to: comment)
        self.replyTarget = CommentReplyTarget(comment: comment, thread: thread)
        self.isFocused = true
    }

    private func cancelReply() {
        guard !self.isPostingReply else { return }
        // A mention nothing was typed after goes with the reply it was for.
        if CommentReplyDraft.isUntouched(self.draft, replyingTo: self.replyTarget?.comment) {
            self.draft = ""
        }
        self.replyTarget = nil
    }

    private func post() {
        let text = self.draft
        guard let target = self.replyTarget else {
            Task {
                // The field is left alone if it changed while the comment was posted.
                if await self.viewModel.postComment(text: text), self.replyTarget == nil, self.draft == text {
                    self.draft = ""
                }
            }
            return
        }
        let author = self.accountService.currentAccount.map { account in
            (name: account.handle ?? account.name, avatarURL: account.thumbnailURL)
        }
        Task {
            let posted = await self.viewModel.postReply(text: text, to: target.comment, inThread: target.thread, author: author)
            // The field is left alone if it moved on or changed while the reply was posted.
            if posted, self.replyTarget == target, self.draft == text {
                self.draft = ""
                self.replyTarget = nil
            }
        }
    }
}

// MARK: - WatchComments

struct WatchComments: View {
    let viewModel: YouTubeWatchViewModel
    var showsTitle = true
    /// Runs before a tap on a commenter opens their channel: the sheet closes itself.
    var beforeNavigating: (() -> Void)?
    /// Starts a reply to a comment in a thread, where there is a field to write it in.
    var reply: ((YouTubeComment, YouTubeComment) -> Void)?

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 16) {
            if self.showsTitle {
                Text(String(localized: "Comments"))
                    .font(.headline)
            }
            ForEach(self.viewModel.comments) { comment in
                CommentThread(
                    comment: comment,
                    viewModel: self.viewModel,
                    beforeNavigating: self.beforeNavigating,
                    reply: self.reply
                )
            }
            if self.viewModel.isLoadingComments {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if self.viewModel.canLoadMoreComments {
                Button(String(localized: "Load More")) {
                    Task { await self.viewModel.loadMoreComments() }
                }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity)
            }
        }
        .task(id: self.viewModel.data.commentsContinuation) {
            if self.viewModel.comments.isEmpty, self.viewModel.canLoadMoreComments {
                await self.viewModel.loadMoreComments()
            }
        }
    }
}

// MARK: - CommentThread

/// A comment with its like button and, once asked for, its replies. Replies written here stand
/// at the thread's end until YouTube lists them itself.
private struct CommentThread: View {
    @Environment(AuthService.self) private var authService

    let comment: YouTubeComment
    let viewModel: YouTubeWatchViewModel
    var beforeNavigating: (() -> Void)?
    var reply: ((YouTubeComment, YouTubeComment) -> Void)?

    /// The replies that were loaded are folded away again; a reply just posted still shows.
    @State private var hidesReplies = false

    var body: some View {
        let replies = self.hidesReplies ? [] : (self.viewModel.repliesByComment[self.comment.id] ?? [])
        let posted = self.viewModel.postedReplies[self.comment.id] ?? []
        VStack(alignment: .leading, spacing: 10) {
            CommentRow(comment: self.comment, beforeNavigating: self.beforeNavigating) {
                self.actions
            }
            if !replies.isEmpty || !posted.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(replies) { reply in
                        CommentRow(comment: reply, beforeNavigating: self.beforeNavigating) {
                            self.replyButton(for: reply)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    ForEach(posted) { reply in
                        CommentRow(comment: reply, beforeNavigating: self.beforeNavigating) {
                            EmptyView()
                        }
                        .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.leading, 42)
            }
        }
        .animation(.easeOut(duration: 0.2), value: posted.count)
        .animation(.easeOut(duration: 0.2), value: self.hidesReplies)
    }

    private var actions: some View {
        HStack(spacing: 16) {
            let isLiked = self.viewModel.likedComments.contains(self.comment.id)
            // Signed out, Like and Dislike are there and disabled, as on the Mac, not missing.
            let isSignedOut = !self.authService.hasPersonalAccount
            if isSignedOut || self.comment.likeAction != nil {
                Button {
                    Task { await self.viewModel.likeComment(self.comment) }
                } label: {
                    Label(self.comment.likeCountText ?? "", systemImage: isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Like"))
                .accessibilityAddTraits(isLiked ? .isSelected : [])
                .disabled(isSignedOut)
            } else if let likes = self.comment.likeCountText, !likes.isEmpty {
                Label(likes, systemImage: "hand.thumbsup")
            }
            if isSignedOut || self.comment.dislikeAction != nil {
                let isDisliked = self.viewModel.dislikedComments.contains(self.comment.id)
                Button {
                    Task { await self.viewModel.dislikeComment(self.comment) }
                } label: {
                    Image(systemName: isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                        .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Dislike"))
                .accessibilityAddTraits(isDisliked ? .isSelected : [])
                .disabled(isSignedOut)
            }
            if self.comment.repliesContinuation != nil, self.viewModel.repliesByComment[self.comment.id] != nil {
                // Loaded once, the thread folds and unfolds without asking YouTube again.
                Button {
                    self.hidesReplies.toggle()
                } label: {
                    Label(
                        self.hidesReplies ? String(localized: "Replies") : String(localized: "Hide replies"),
                        systemImage: "bubble.left.and.bubble.right"
                    )
                }
                .buttonStyle(.plain)
            }
            if self.comment.repliesContinuation != nil, self.viewModel.repliesByComment[self.comment.id] == nil {
                if self.viewModel.loadingReplies.contains(self.comment.id) {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Button {
                        Task { await self.viewModel.loadReplies(for: self.comment) }
                    } label: {
                        Label(String(localized: "Replies"), systemImage: "bubble.left.and.bubble.right")
                    }
                    .buttonStyle(.plain)
                }
            }
            self.replyButton(for: self.comment)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }

    /// Reply, under a comment YouTube takes replies to, where there is a field to write one in.
    @ViewBuilder
    private func replyButton(for comment: YouTubeComment) -> some View {
        if let reply = self.reply, comment.replyParams != nil {
            Button {
                reply(comment, self.comment)
            } label: {
                Label(String(localized: "Reply"), systemImage: "arrowshape.turn.up.left")
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Reply to comment"))
        }
    }
}

// MARK: - CommentRow

private struct CommentRow<Actions: View>: View {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player

    let comment: YouTubeComment
    var beforeNavigating: (() -> Void)?
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            Button {
                if let channelId = self.comment.authorChannelId {
                    self.beforeNavigating?()
                    self.router.open(.channel(id: channelId, name: self.comment.author))
                }
            } label: {
                ChannelAvatar(url: self.comment.authorAvatarURL, size: 32)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(self.comment.author)
            VStack(alignment: .leading, spacing: 4) {
                Text([self.comment.author, self.comment.publishedText].compactMap(\.self).joined(separator: " · "))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                // Its times seek the video of the page, while that is the one playing, as on the Mac.
                LinkedText(
                    text: self.comment.text,
                    duration: self.player.currentVideo?.videoId == self.router.watchedVideo?.videoId ? self.player.duration : 0,
                    beforeNavigating: self.beforeNavigating
                )
                .font(.subheadline)
                .textSelection(.enabled)
                self.actions()
            }
        }
    }
}
