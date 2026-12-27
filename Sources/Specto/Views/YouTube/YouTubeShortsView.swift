import SwiftUI

// MARK: - YouTubeShortsView

/// Shorts on the Mac (ADR-0084): one short to a page, the next one a scroll, ↓ or Page Down
/// away and the one before a scroll, ↑ or Page Up back. The short the pager stands on plays on
/// its page, with its channel, title, Like, Dislike, Comments, Share and More beside it, as the
/// iPhone's Shorts page has them over the video.
///
/// No short starts by itself. The pager starts a short only after a hand asked for one: a click
/// on the Shorts tab (its first page), a scroll, a key, or a click on a short. Arriving any other
/// way (a launch on Shorts, Last Used, back from YouTube Music, another account, Back from a page
/// kept on the tab) shows the short standing still under a Play mark.
struct YouTubeShortsView: View {
    let viewModel: YouTubeShortsViewModel

    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @Environment(YouTubeViewModelStore.self) private var store

    /// The short the pager stands on.
    @State private var currentShortId: String?
    /// A hand asked for a short since the page came: the short stood on plays.
    @State private var startedByHand = false
    /// The short whose comments are open beside it.
    @State private var comments: YouTubeWatchViewModel?
    @FocusState private var pagerFocused: Bool

    /// The page after the last short.
    private static let endPage = "shorts.end"
    private static let commentsWidth: CGFloat = 380
    /// A short, its buttons and the comments side by side.
    private static let widthForCommentsBeside: CGFloat = 900
    @State private var width: CGFloat = 0
    /// The comments panel's draft and reveal, for the short whose comments are open.
    @State private var commentDraft = ""
    @State private var commentsReveal = ScrollRowReveal(initial: 6, step: 12)

    var body: some View {
        Group {
            switch self.viewModel.loadingState {
            case .idle, .loading:
                LoadingView()
            case let .error(error):
                ErrorView(
                    title: error.title,
                    message: error.message,
                    isRetryable: error.isRetryable
                ) {
                    Task {
                        await self.viewModel.refresh()
                    }
                }
            case .loaded, .loadingMore:
                if self.viewModel.shorts.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "No Shorts right now"), systemImage: "rectangle.portrait.on.rectangle.portrait.angled")
                    } description: {
                        Text("Shorts from your feed appear here.", comment: "Empty Shorts surface description")
                    }
                } else {
                    // Comments sit beside the short where both fit, and over the pager in a
                    // narrow window, where beside it they would squeeze the short away.
                    ZStack(alignment: .trailing) {
                        self.pager
                            .padding(
                                .trailing,
                                self.comments != nil && self.width >= Self.widthForCommentsBeside ? Self.commentsWidth : 0
                            )
                        if let comments = self.comments {
                            self.commentsPanel(comments)
                                .transition(.move(edge: .trailing).combined(with: .opacity))
                        }
                    }
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        self.width = width
                    }
                    .animation(AppAnimation.standard, value: self.comments.map { ObjectIdentifier($0) })
                }
            }
        }
        .navigationTitle(Text("Shorts", comment: "YouTube Shorts title"))
        // Keyed on the view-model identity so a cold-launch account swap (which
        // rebuilds the model) re-fires the load instead of leaving the fresh,
        // idle model stuck. See YouTubeHomeView for the full rationale.
        .task(id: ObjectIdentifier(self.viewModel)) {
            // The tab's change handler runs as the page is built: let it say how it came.
            await Task.yield()
            self.startedByHand = self.store.takeShortsArrivalByHand()
            self.currentShortId = nil
            self.comments = nil
            await self.viewModel.load()
            self.standOnFirstShort()
        }
        .youtubePageRefreshable {
            // A new feed starts again from its first short; it plays if one was playing.
            self.currentShortId = nil
            self.comments = nil
            await self.viewModel.refresh()
            guard !Task.isCancelled else { return }
            self.standOnFirstShort()
        }
        // The bar shows the playing short's channel (name, avatar, Subscribe)
        // once its watch page is in, as for any other video.
        .task(id: self.youtubePlayer.currentVideo?.videoId) {
            await self.loadCurrentShortDetails()
        }
        // The pager on screen with its shorts: a short that ends plays again, and Next is the
        // next short (`ShortsFeedPlayback`). A page pushed over it covers it.
        .onAppear {
            ShortsFeedPlayback.shared.show(self.viewModel.shorts, of: ObjectIdentifier(self.viewModel))
        }
        .onChange(of: self.viewModel.shorts) { _, shorts in
            ShortsFeedPlayback.shared.show(shorts, of: ObjectIdentifier(self.viewModel))
        }
        .onChange(of: self.store.navigationPath.isEmpty, initial: true) { _, isEmpty in
            ShortsFeedPlayback.shared.isCovered = !isEmpty
            // Back on the pager: the arrows and Space are the pager's again.
            if isEmpty {
                self.pagerFocused = true
            }
            // A page over the pager (the channel, the short's own page) pauses the short, which
            // would play on unseen; Back finds it paused. Its own page takes it over instead.
            if !isEmpty, let current = self.youtubePlayer.currentVideo,
               self.viewModel.shorts.contains(where: { $0.videoId == current.videoId }),
               self.store.navigationPath.last?.watchVideoId != current.videoId,
               self.youtubePlayer.isPlaying
            {
                self.youtubePlayer.pause()
            }
        }
        .onDisappear {
            ShortsFeedPlayback.shared.leave(ObjectIdentifier(self.viewModel))
            self.stopIfPlayingShort()
        }
        // Next moved the player to the feed's next short: the pager goes there.
        .onChange(of: self.youtubePlayer.currentVideo?.videoId) { _, videoId in
            guard let videoId, videoId != self.currentShortId,
                  self.viewModel.shorts.contains(where: { $0.videoId == videoId }),
                  ShortsFeedPlayback.shared.plays(videoId, in: self.youtubePlayer)
            else { return }
            withAnimation(AppAnimation.standard) {
                self.currentShortId = videoId
            }
        }
    }

    // MARK: - Pager

    private var pager: some View {
        ScrollView(.vertical) {
            LazyVStack(spacing: 0) {
                ForEach(self.viewModel.shorts) { short in
                    YouTubeShortPage(
                        short: short,
                        channel: self.viewModel.channel(for: short),
                        isPlayingHere: self.isPresenting(short),
                        isStoodOn: short.videoId == self.currentShortId,
                        standsStill: short.videoId == self.currentShortId && !self.startedByHand,
                        commentsOpen: self.comments?.video.videoId == short.videoId,
                        clickVideo: { self.clickVideo(short) },
                        openChannel: { self.openChannel(of: short) },
                        toggleComments: { self.toggleComments(for: short) },
                        openVideoPage: { self.openVideoPage(short) }
                    )
                    .containerRelativeFrame(.vertical)
                    .id(short.videoId)
                }
                self.endOfFeed
                    .containerRelativeFrame(.vertical)
                    .id(Self.endPage)
            }
            .scrollTargetLayout()
        }
        // Viewport-relative `.paging` accumulates the asymmetric navigation-bar
        // and player-bar safe-area offset on every page. Align the explicit
        // row targets instead; `.alwaysByOne` moves one short per scroll, however hard.
        .scrollTargetBehavior(.viewAligned(limitBehavior: .alwaysByOne))
        .scrollPosition(id: self.$currentShortId)
        .scrollIndicators(.hidden)
        .onScrollPhaseChange { oldPhase, phase in
            // A scroll by hand asks for the short it stops on: the move to it plays it, and a
            // scroll that comes back to the same short starts that one.
            if phase == .interacting {
                self.startedByHand = true
            } else if phase == .idle, oldPhase != .idle, self.startedByHand,
                      let shortId = self.currentShortId, shortId != Self.endPage,
                      self.youtubePlayer.currentVideo?.videoId != shortId
            {
                self.play(shortId: shortId)
            }
        }
        .background(.black)
        .focusable()
        .focused(self.$pagerFocused)
        .focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .pageUp, .pageDown, .space]) { press in
            self.handleKey(press.key)
        }
        .onAppear {
            self.pagerFocused = true
        }
        .onChange(of: self.currentShortId) { _, shortId in
            self.comments = nil
            guard let shortId else { return }
            if shortId == Self.endPage {
                // Paused, not stopped: the next feed's first short plays in the same web view.
                if self.youtubePlayer.isPlaying {
                    self.youtubePlayer.pause()
                }
            } else if self.startedByHand {
                self.play(shortId: shortId)
            }
        }
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.shortsPager)
        .accessibilityLabel(self.pagerAccessibilityLabel)
    }

    /// The page after the last short: a new feed on request.
    private var endOfFeed: some View {
        VStack(spacing: 14) {
            Image(systemName: "checkmark.circle")
                .font(.system(size: 36))
                .foregroundStyle(.white.opacity(0.8))
            Text(String(localized: "You're All Caught Up"))
                .font(.title3.weight(.semibold))
                .foregroundStyle(.white)
            Button(String(localized: "Load New Shorts")) {
                YouTubePageRefresh.shared.request()
            }
            .compatGlassButton()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var pagerAccessibilityLabel: String {
        guard let currentShortId, let index = self.viewModel.shorts.firstIndex(where: { $0.videoId == currentShortId }) else {
            return String(localized: "Shorts")
        }
        return String(localized: "Short \(index + 1) of \(self.viewModel.shorts.count)")
    }

    // MARK: - Moving and playing

    private func standOnFirstShort() {
        guard let first = self.viewModel.shorts.first else { return }
        self.currentShortId = first.videoId
        if self.startedByHand {
            self.play(shortId: first.videoId)
        }
    }

    private func handleKey(_ key: KeyEquivalent) -> KeyPress.Result {
        switch key {
        case .space:
            self.togglePlayback()
        case .upArrow, .pageUp:
            self.move(by: -1)
        case .downArrow, .pageDown:
            self.move(by: 1)
        default:
            return .ignored
        }
        return .handled
    }

    /// Goes to the short `offset` pages away; past the last one is the end page.
    private func move(by offset: Int) {
        let ids = self.viewModel.shorts.map(\.videoId) + [Self.endPage]
        let index = self.currentShortId.flatMap { ids.firstIndex(of: $0) } ?? 0
        let target = min(max(0, index + offset), ids.count - 1)
        guard ids[target] != self.currentShortId else { return }
        self.startedByHand = true
        withAnimation(AppAnimation.standard) {
            self.currentShortId = ids[target]
        }
    }

    /// Space: plays the short stood on, or pauses and resumes it.
    private func togglePlayback() {
        guard let shortId = self.currentShortId, shortId != Self.endPage else { return }
        self.startedByHand = true
        if self.youtubePlayer.currentVideo?.videoId == shortId {
            if self.youtubePlayer.isPlaying {
                self.youtubePlayer.pause()
            } else {
                self.youtubePlayer.resume()
            }
        } else {
            self.play(shortId: shortId)
        }
    }

    /// A click on a short's video: pauses or resumes the one playing, starts any other.
    private func clickVideo(_ short: YouTubeVideo) {
        self.pagerFocused = true
        if short.videoId != self.currentShortId {
            self.startedByHand = true
            withAnimation(AppAnimation.standard) {
                self.currentShortId = short.videoId
            }
            return
        }
        self.togglePlayback()
    }

    /// Whether the live surface belongs to this short.
    private func isPresenting(_ short: YouTubeVideo) -> Bool {
        self.youtubePlayer.currentVideo?.videoId == short.videoId
            && self.youtubePlayer.surfaceLocation == .inline
    }

    private func play(shortId: String) {
        guard let short = self.viewModel.shorts.first(where: { $0.videoId == shortId }) else {
            return
        }
        guard self.youtubePlayer.currentVideo?.videoId != short.videoId else {
            if self.youtubePlayer.surfaceLocation != .inline {
                self.youtubePlayer.dockInline()
            }
            self.youtubePlayer.activeInlineVideoId = short.videoId
            // Back from the end page to the short it paused.
            if !self.youtubePlayer.isPlaying {
                self.youtubePlayer.resume()
            }
            return
        }
        self.youtubePlayer.play(
            video: short,
            usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore
                // A signed-in viewer's shorts already went to YouTube's Shorts page once: no need
                // for each to be sent there first (`ShortsPageRedirect`).
                || ShortsFeedPlayback.shared.playsSignedOut
        )
        self.youtubePlayer.activeInlineVideoId = short.videoId
    }

    /// Leaving the Shorts surface ends shorts playback (a vertical short in
    /// the 16:9 floating window would be all pillarbox).
    private func stopIfPlayingShort() {
        guard let current = self.youtubePlayer.currentVideo,
              self.viewModel.shorts.contains(where: { $0.videoId == current.videoId }),
              self.youtubePlayer.surfaceLocation == .inline
        else {
            return
        }
        self.youtubePlayer.stop()
    }

    // MARK: - The short's buttons

    private func openChannel(of short: YouTubeVideo) {
        guard let channelId = short.channelId ?? self.viewModel.channel(for: short)?.id else { return }
        self.store.navigationPath.append(.channel(channelId: channelId))
    }

    /// The short's own page, with its description and everything a video's page offers.
    private func openVideoPage(_ short: YouTubeVideo) {
        self.store.navigationPath.append(.watch(short))
    }

    private func toggleComments(for short: YouTubeVideo) {
        if self.comments?.video.videoId == short.videoId {
            self.comments = nil
            return
        }
        let model = YouTubeWatchViewModel(video: short, client: self.store.client)
        if self.comments?.video.videoId != short.videoId {
            self.commentDraft = ""
            self.commentsReveal = ScrollRowReveal(initial: 6, step: 12)
        }
        self.comments = model
        let details = self.viewModel.details[short.videoId]
        Task {
            if let details {
                await model.loadComments(from: details)
            } else {
                await model.load()
            }
        }
    }

    private func commentsPanel(_ model: YouTubeWatchViewModel) -> some View {
        ScrollView {
            YouTubeCommentsSection(
                viewModel: model,
                commentDraft: self.$commentDraft,
                commentsReveal: self.$commentsReveal
            )
            .padding(20)
        }
        .frame(width: Self.commentsWidth)
        .frame(maxHeight: .infinity)
        .background(.background)
        .overlay(alignment: .topTrailing) {
            Button {
                self.comments = nil
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 11, weight: .semibold))
                    .frame(width: 24, height: 24)
            }
            .buttonStyle(.plain)
            .compatGlass(interactive: true, in: Circle())
            .padding(12)
            .accessibilityLabel(String(localized: "Close Comments"))
        }
    }

    /// Hands the player the playing short's channel and counts, from its
    /// watch page, when the short is one of this page's.
    private func loadCurrentShortDetails() async {
        guard let videoId = self.youtubePlayer.currentVideo?.videoId,
              self.viewModel.shorts.contains(where: { $0.videoId == videoId }),
              let data = await self.viewModel.loadDetails(for: videoId),
              self.youtubePlayer.currentVideo?.videoId == videoId
        else { return }
        self.youtubePlayer.setCurrentDetails(YouTubeWatchDetails(
            channel: data.channel,
            viewCountText: data.viewCountText,
            publishedText: data.publishedText
        ))
    }
}

// MARK: - YouTubeShortPage

/// One page of the pager: the short, 9:16, its still or the video itself while it plays here,
/// and beside it the channel, the title and the buttons.
private struct YouTubeShortPage: View {
    let short: YouTubeVideo
    let channel: YouTubeChannel?
    let isPlayingHere: Bool
    /// The pager stands on this short: the tour points at its buttons.
    let isStoodOn: Bool
    /// The pager stands on this short, and no hand has asked for it yet: Play shows over it.
    let standsStill: Bool
    let commentsOpen: Bool
    let clickVideo: () -> Void
    let openChannel: () -> Void
    let toggleComments: () -> Void
    let openVideoPage: () -> Void

    @Environment(YouTubePlayerService.self) private var player

    var body: some View {
        HStack(alignment: .bottom, spacing: 20) {
            self.video
            self.column
                .frame(width: 220, alignment: .leading)
                .tourAnchor(.shortsControls, arrowEdge: .leading, isEnabled: self.isStoodOn)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.vertical, 12)
        .youtubeVideoContextMenu(for: self.short)
    }

    private var video: some View {
        // A 9:16 frame the picture fills: a wide thumbnail would otherwise widen the page.
        Color.black
            .aspectRatio(9 / 16, contentMode: .fit)
            .overlay {
                self.picture
            }
            .overlay {
                if self.standsStill, !self.isPlayingHere {
                    Image(systemName: "play.fill")
                        .font(.system(size: 30, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 72, height: 72)
                        .compatGlass(in: Circle())
                        .accessibilityLabel(String(localized: "Play"))
                }
            }
            .clipShape(.rounded(CornerRadius.large))
            .contentShape(.rect)
            .onTapGesture(perform: self.clickVideo)
            .accessibilityElement(children: .combine)
            .accessibilityLabel(self.short.title)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction(.default, self.clickVideo)
            .accessibilityAction(named: String(localized: "Play or Pause"), self.clickVideo)
    }

    private var picture: some View {
        Group {
            if self.isPlayingHere {
                YouTubeWatchSurfaceView(expectedVideoId: self.short.videoId)
            } else {
                CachedAsyncImage(
                    url: self.short.thumbnailURL,
                    targetSize: CGSize(width: 540, height: 960)
                ) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Rectangle()
                        .fill(.black)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var column: some View {
        VStack(alignment: .leading, spacing: 14) {
            Button(action: self.openChannel) {
                HStack(spacing: 8) {
                    CachedAsyncImage(url: self.channel?.thumbnailURL, targetSize: CGSize(width: 72, height: 72)) { image in
                        image.resizable().scaledToFill()
                    } placeholder: {
                        Circle().fill(.quaternary)
                    }
                    .frame(width: 32, height: 32)
                    .clipShape(.circle)
                    Text(self.short.channelName ?? self.channel?.name ?? "")
                        .font(.system(size: 13, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .buttonStyle(.plain)
            .help(String(localized: "Open the channel"))

            Text(self.short.title)
                .font(.system(size: 13, weight: .semibold))
                .lineLimit(3)
            if let views = self.short.viewCountText {
                Text(views)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }

            HStack(spacing: 8) {
                self.columnButton(
                    String(localized: "Like"),
                    systemImage: self.isRated(.like) ? "hand.thumbsup.fill" : "hand.thumbsup",
                    isSelected: self.isRated(.like)
                ) {
                    Task { await self.player.toggleLike() }
                }
                .disabled(!self.isCurrent)
                self.columnButton(
                    String(localized: "Dislike"),
                    systemImage: self.isRated(.dislike) ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                    isSelected: self.isRated(.dislike)
                ) {
                    Task { await self.player.toggleDislike() }
                }
                .disabled(!self.isCurrent)
                self.columnButton(
                    String(localized: "Comments"),
                    systemImage: self.commentsOpen ? "text.bubble.fill" : "text.bubble",
                    isSelected: self.commentsOpen,
                    action: self.toggleComments
                )
                if let url = self.short.shareURL {
                    ShareLink(item: url) {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 14))
                            .frame(width: 36, height: 36)
                            .compatGlass(interactive: true, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .help(String(localized: "Share"))
                }
                Menu {
                    Button(String(localized: "Open Video Page"), action: self.openVideoPage)
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 14))
                        .frame(width: 36, height: 36)
                        .compatGlass(interactive: true, in: Circle())
                }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
                .help(String(localized: "More"))
            }
        }
        .foregroundStyle(.white)
    }

    private var isCurrent: Bool {
        self.player.currentVideo?.videoId == self.short.videoId
    }

    private func isRated(_ rating: YouTubeRating) -> Bool {
        self.isCurrent && self.player.currentRating == rating
    }

    private func columnButton(
        _ title: String,
        systemImage: String,
        isSelected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: systemImage)
                .font(.system(size: 14))
                .frame(width: 36, height: 36)
                .compatGlass(interactive: true, in: Circle())
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let shortsPager = "youtubeContent.shortsPager"
}
