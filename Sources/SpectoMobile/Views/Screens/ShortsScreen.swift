import SwiftUI
import UIKit

// MARK: - ShortsScreen

/// Shorts: the short videos YouTube picks, one to a page that fills the screen. A swipe up brings
/// the next and a swipe down the one before, and the one the feed stands on plays where it
/// stands, as on the Mac (`Sources/Specto/Views/YouTube/YouTubeShortsView.swift`).
///
/// A short plays in the feed, in the player every video plays in, and not on a video's page: it
/// has no mini player, it plays again when it ends (`ShortsFeedPlayback`), and leaving the feed
/// ends it. Its own page, with the description and everything a video's page offers, is in the
/// More menu.
struct ShortsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router

    /// Whether this is a tab's first screen rather than a page pushed from You.
    var isTab = false

    @State private var viewModel: YouTubeShortsViewModel?
    @State private var playerBarPlace = PlayerBarPlace.shared
    /// The short whose comments are open, as its page would load them.
    @State private var comments: YouTubeWatchViewModel?
    /// The short whose own page was asked for beside its open comments. A page does not go up
    /// above an open sheet: it opens once the comments are gone.
    @State private var pageOwed: YouTubeVideo?

    var body: some View {
        ZStack {
            // The shorts stand on black, and so does what stands in for them while they load.
            Color.black
                .ignoresSafeArea()
            if let viewModel = self.viewModel {
                ShortsFeed(
                    viewModel: viewModel,
                    showComments: { short in
                        // The feed stays in reach beside an open sheet: asked again, the
                        // comments are another short's.
                        self.comments?.cancel()
                        self.comments = YouTubeWatchViewModel(video: short, client: self.services.youtubeClient)
                    },
                    openPage: { short in
                        guard self.comments != nil else {
                            self.router.open(video: short)
                            return
                        }
                        self.pageOwed = short
                        self.comments?.cancel()
                        self.comments = nil
                    }
                )
            }
        }
        .environment(\.colorScheme, .dark)
        // The page is the short, from edge to edge. Pushed from You it has no bar: a swipe from
        // the screen's left edge goes back (`keepsBackSwipe`: UIKit drops it with the bar), and a
        // bar with a title only lay over the video. As a tab it keeps the two controls every
        // tab's first screen has, and nothing behind them.
        .navigationTitle(String(localized: "Shorts"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(self.isTab ? .visible : .hidden, for: .navigationBar)
        .keepsBackSwipe(!self.isTab)
        // Not in a wide iPad window, where the title's place is the Mac's tab bar (`IPadMacTabBar`).
        .toolbar(removing: self.isTab && !self.playerBarPlace.hasPlayerBar ? .title : nil)
        .toolbarBackgroundVisibility(.hidden, for: .navigationBar)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .toolbar {
            if self.isTab {
                ModeToolbarItem()
                NotificationsToolbarItem()
                AccountToolbarItem()
            }
        }
        // Outside the feed's dark colors: the comments are a sheet like any other.
        .sheet(isPresented: Binding(
            get: { self.comments != nil },
            set: { isShown in
                if !isShown {
                    self.comments?.cancel()
                    self.comments = nil
                }
            }
        ), onDismiss: {
            if let short = self.pageOwed {
                self.pageOwed = nil
                self.router.open(video: short)
            }
        }, content: {
            if let comments = self.comments {
                CommentsSheet(viewModel: comments)
                    // One sheet per short: what was being written under another is not kept.
                    .id(ObjectIdentifier(comments))
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
                    .task(id: ObjectIdentifier(comments)) {
                        // The comments hang on the video's page, which names where they start.
                        await comments.load()
                    }
            }
        })
        // The feed can be swiped above the open sheet. Once another short plays, the comments
        // are no longer those of what is on screen, and the sheet goes.
        .onChange(of: self.player.currentVideo?.videoId) { _, videoId in
            if let comments = self.comments, comments.video.videoId != videoId {
                comments.cancel()
                self.comments = nil
            }
        }
        .task(id: self.authService.state.isInitializing) {
            if self.viewModel == nil {
                self.viewModel = YouTubeShortsViewModel(client: self.services.youtubeClient)
            }
            // Asked before the saved sign-in has been read, YouTube answers as to a stranger.
            guard !self.authService.state.isInitializing else { return }
            await self.viewModel?.load()
        }
    }
}

// MARK: - ShortsFeed

/// The pages, and which of them plays.
private struct ShortsFeed: View {
    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router

    let viewModel: YouTubeShortsViewModel
    let showComments: (YouTubeVideo) -> Void
    let openPage: (YouTubeVideo) -> Void

    /// The page the feed stands on, once it has moved: a short's video ID, or `endPage`.
    @State private var position: String?
    /// The feed came on screen by a tab or a link, and has not left that way.
    @State private var isOnScreen = false
    /// The feed went out of sight under a video's page or the full screen player, not away.
    @State private var wasCovered = false
    /// Starts the short the feed came to stand on, a moment after it did.
    @State private var startTask: Task<Void, Never>?
    /// The short the player moved on to by itself, until the feed stands on it.
    @State private var followedShortId: String?
    @State private var fullScreen = YouTubeVideoWindowController.shared
    @State private var playerBarPlace = PlayerBarPlace.shared

    /// The page after the last short.
    private static let endPage = "shorts.end"

    /// A finger's way past a page takes less than this; a page it stops on is started.
    private static let startDelay: Duration = .milliseconds(150)

    private var feedID: ObjectIdentifier {
        ObjectIdentifier(self.viewModel)
    }

    /// The page the feed stands on: the first short until it has moved.
    private var shownId: String? {
        self.position ?? self.viewModel.shorts.first?.videoId
    }

    var body: some View {
        Group {
            if self.viewModel.shorts.isEmpty {
                PageStateView(state: self.viewModel.loadingState, isEmpty: true) {
                    await self.viewModel.refresh()
                } empty: {
                    ContentUnavailableView(
                        String(localized: "No Shorts right now"),
                        systemImage: "rectangle.portrait.on.rectangle.portrait.angled",
                        description: Text("Shorts from your feed appear here.", comment: "Empty Shorts surface description")
                    )
                }
            } else {
                self.pager
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.35), value: self.viewModel.shorts.isEmpty)
        // The lock screen names the playing short's channel once its watch page is in, as for
        // any other video; the page's own caption shows it from the same answer.
        .task(id: self.player.currentVideo?.videoId) {
            await self.loadPlayingShortDetails()
        }
    }

    // MARK: Pager

    /// The page's layout, clear of the bars, the iPad's player bar too, which isn't in its safe area
    /// (seen on the Shorts tab, 2026-12-14). A page stays the scroll view's height, so none drifts.
    private static func layout(_ proxy: GeometryProxy, playerBarTop: CGFloat?) -> ShortPageLayout {
        var size = proxy.size
        var insets = proxy.safeAreaInsets
        if let playerBarTop {
            let overlap = proxy.frame(in: .global).maxY - playerBarTop
            if overlap > 0 {
                size.height = max(1, size.height - overlap)
                insets.bottom += overlap
            }
        }
        return ShortPageLayout(safeSize: size, insets: insets)
    }

    private var pager: some View {
        GeometryReader { proxy in
            let layout = Self.layout(proxy, playerBarTop: self.playerBarPlace.barTop)
            ScrollView(.vertical) {
                LazyVStack(spacing: 0) {
                    ForEach(self.viewModel.shorts) { short in
                        ShortPage(
                            short: short,
                            viewModel: self.viewModel,
                            layout: layout,
                            isShown: short.videoId == self.shownId,
                            start: { self.start(pageId: short.videoId, byHand: true) },
                            showComments: { self.showComments(short) },
                            openPage: { self.openPage(short) }
                        )
                        .frame(width: layout.page.width, height: layout.page.height)
                        .id(short.videoId)
                    }
                    ShortsEndPage {
                        await self.startOver()
                    }
                    .frame(width: layout.page.width, height: layout.page.height)
                    .id(Self.endPage)
                }
                .scrollTargetLayout()
            }
            // A page is the whole screen, under the bars too, so a page's height is the scroll
            // view's and pages never drift against it.
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: self.$position, anchor: .center)
            .scrollIndicators(.hidden)
            .ignoresSafeArea(edges: .vertical)
        }
        .onAppear {
            self.arrive()
        }
        .onDisappear {
            self.leave()
        }
        .onChange(of: self.shownId) {
            self.scheduleStart(after: Self.startDelay)
        }
        .onChange(of: self.viewModel.shorts.map(\.videoId)) {
            // A feed that changes where it stands: today a new feed takes the pager down and
            // builds it again, which says so in `arrive`, but the player must not depend on it.
            if self.isOnScreen {
                ShortsFeedPlayback.shared.show(self.viewModel.shorts, of: self.feedID)
            }
        }
        .onChange(of: self.player.currentVideo?.videoId) { _, videoId in
            self.follow(videoId)
        }
    }

    // MARK: Coming and going

    private func arrive() {
        self.isOnScreen = true
        ShortsFeedPlayback.shared.show(self.viewModel.shorts, of: self.feedID)
        // Back in sight from under a video's page: what plays now is that page's doing.
        if self.wasCovered {
            self.wasCovered = false
            return
        }
        self.scheduleStart(after: .zero)
    }

    private func leave() {
        // Under a video's page, or under the full screen player (where YouTube's cookie question
        // is answered, `CookieChoice`), the feed is covered, not left.
        if self.router.isWatchPagePresented || self.fullScreen.isFullScreen {
            self.wasCovered = true
            return
        }
        self.isOnScreen = false
        self.startTask?.cancel()
        self.followedShortId = nil
        ShortsFeedPlayback.shared.leave(self.feedID)
        self.stopFeedPlayback()
    }

    /// A new feed, from its first short.
    private func startOver() async {
        self.position = nil
        await self.viewModel.refresh()
    }

    // MARK: Playing

    /// Starts what the feed stands on, a moment after it came to stand there: a page a finger
    /// is only dragging past is not started, and the short before it plays on meanwhile.
    private func scheduleStart(after delay: Duration) {
        self.startTask?.cancel()
        guard self.isOnScreen, let pageId = self.shownId else { return }
        self.startTask = Task {
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self.start(pageId: pageId, byHand: false)
        }
    }

    /// - Parameter byHand: the page was tapped, which also starts a short that stands paused.
    private func start(pageId: String, byHand: Bool) {
        // A video's page lies over the feed: what plays is that page's to say.
        guard self.isOnScreen, !self.router.isWatchPagePresented, !self.fullScreen.isFullScreen else { return }
        if let followed = self.followedShortId {
            // On the way to the short the player moved on to: the pages passed are not started.
            guard pageId == followed else { return }
            self.followedShortId = nil
        }
        guard let short = self.viewModel.shorts.first(where: { $0.videoId == pageId }) else {
            // Past the last short nothing plays.
            self.stopFeedPlayback()
            return
        }
        guard self.player.currentVideo?.videoId != short.videoId else {
            // The player has it: it came here by Next or Previous, or it is in the mini player
            // (its own page was opened and put away), from where it comes back.
            if self.player.surfaceLocation != .inline {
                self.player.dockInline()
            }
            self.player.activeInlineVideoId = short.videoId
            if byHand, !self.player.isPlaying {
                self.player.resume()
            }
            return
        }
        self.player.play(
            video: short,
            usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore
                // No need for each short to be sent to YouTube's Shorts page first (`ShortsPageRedirect`).
                || ShortsFeedPlayback.shared.playsSignedOut
        )
        self.player.activeInlineVideoId = short.videoId
    }

    /// The player moved on to another of the feed's shorts by itself (Next or Previous on the
    /// lock screen or on headphones): the feed goes there.
    private func follow(_ videoId: String?) {
        // A video that is not the feed's (Previous went back past the feed) can take the web
        // page the short played in: its captions go back where a video's page has them.
        if let videoId, !self.viewModel.shorts.contains(where: { $0.videoId == videoId }) {
            YouTubeWatchWebView.shared.liftCaptions(nil)
        }
        guard self.isOnScreen, !self.router.isWatchPagePresented, let videoId, videoId != self.shownId,
              let target = self.viewModel.shorts.firstIndex(where: { $0.videoId == videoId })
        else { return }
        self.startTask?.cancel()
        self.followedShortId = videoId
        let shown = self.viewModel.shorts.firstIndex { $0.videoId == self.shownId }
        // To the page next door in a move; further than that at once, past nothing.
        let isNextDoor = shown.map { abs($0 - target) == 1 } ?? false
        withAnimation(isNextDoor ? .smooth(duration: 0.4) : nil) {
            self.position = videoId
        }
        Task {
            // Should the feed not get there (a finger took it elsewhere), it is free again.
            try? await Task.sleep(for: .seconds(1))
            if self.followedShortId == videoId {
                self.followedShortId = nil
            }
        }
    }

    /// Leaving the feed ends the short that plays in it. One that was taken to the mini player
    /// (its own page was opened and put away) is a video like any other, and stays.
    private func stopFeedPlayback() {
        guard let current = self.player.currentVideo, self.player.surfaceLocation == .inline,
              self.viewModel.shorts.contains(where: { $0.videoId == current.videoId })
        else { return }
        self.player.stop()
    }

    /// Hands the player the playing short's channel and counts, from its watch page, when the
    /// short is one of this feed's.
    private func loadPlayingShortDetails() async {
        guard let videoId = self.player.currentVideo?.videoId,
              self.viewModel.shorts.contains(where: { $0.videoId == videoId }),
              let data = await self.viewModel.loadDetails(for: videoId),
              self.player.currentVideo?.videoId == videoId
        else { return }
        self.player.setCurrentDetails(YouTubeWatchDetails(
            channel: data.channel,
            viewCountText: data.viewCountText,
            publishedText: data.publishedText
        ))
    }
}

// MARK: - ShortPageLayout

/// Where a short stands on its page, and how what is drawn over it keeps clear of the bars.
private struct ShortPageLayout: Equatable {
    /// The whole page: as wide as the bars leave room for, and the screen's height.
    let page: CGSize
    let video: CGSize
    /// How far below the page's middle the video's middle is.
    let videoOffset: CGFloat
    /// How much of the video's lower end lies under the tab bar or the mini player.
    let coveredBelow: CGFloat
    /// The video is narrower than its page (an iPad, a phone on its side).
    let isNarrowerThanPage: Bool
    /// There is room beside the video for the buttons, which otherwise stand on it.
    let buttonsStandBeside: Bool
    /// How far down the video what is drawn at its top starts: below the status bar and, where
    /// there is one, the bar's controls.
    let topClearance: CGFloat

    static let buttonSize: CGFloat = 46
    static let buttonsMargin: CGFloat = 12
    /// How far up the video the web player's captions stand, clear of the short's caption.
    static let captionLift = 0.26

    init(safeSize: CGSize, insets: EdgeInsets) {
        let page = CGSize(width: safeSize.width, height: safeSize.height + insets.top + insets.bottom)
        let widthUnderBars = min(page.width, page.height * 9 / 16)
        if widthUnderBars < page.width - 1 {
            // The page is wider than a short: the short is as high as the bars leave room for.
            let width = max(1, min(page.width, safeSize.height * 9 / 16))
            self.video = CGSize(width: width, height: width * 16 / 9)
            self.videoOffset = (insets.top - insets.bottom) / 2
            self.coveredBelow = 0
            self.isNarrowerThanPage = true
            self.topClearance = 4
        } else {
            // A phone held upright: the short is as wide as the screen, and the bars lie over
            // its ends, which a screen this tall leaves black or nearly so.
            let width = max(1, widthUnderBars)
            self.video = CGSize(width: width, height: width * 16 / 9)
            self.videoOffset = 0
            self.coveredBelow = max(0, (page.height + width * 16 / 9) / 2 - (page.height - insets.bottom))
            self.isNarrowerThanPage = false
            self.topClearance = max(0, insets.top - (page.height - width * 16 / 9) / 2) + 4
        }
        self.page = page
        self.buttonsStandBeside = (page.width - self.video.width) / 2 >= Self.buttonSize + 2 * Self.buttonsMargin
    }
}

// MARK: - ShortPage

/// One short on its page: its still, or the video itself while it is the one that plays, with
/// the channel, the title and the buttons over it. A tap pauses it and starts it again.
private struct ShortPage: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router

    let short: YouTubeVideo
    let viewModel: YouTubeShortsViewModel
    let layout: ShortPageLayout
    /// The feed stands on this page.
    let isShown: Bool
    let start: () -> Void
    let showComments: () -> Void
    let openPage: () -> Void

    @State private var controller = MobilePlaybackController.shared
    @State private var cookieChoice = CookieChoice.shared
    /// The short has shown a picture of its own since it came to play here.
    @State private var hasStarted = false

    var body: some View {
        let layout = self.layout
        self.video
            .onChange(of: self.isRunningHere, initial: true) { _, isRunning in
                if isRunning {
                    self.hasStarted = true
                }
            }
            .onChange(of: self.isPlayingHere) { _, isHere in
                if !isHere {
                    self.hasStarted = false
                }
            }
            // YouTube's web player draws its captions where the short's own caption stands:
            // they go above it for as long as the short plays here, and back when it leaves
            // for its own page or the mini player (the same web page plays it there). Said
            // again once a video has started, since a new page knows nothing of it.
            .task(id: CaptionLift(isHere: self.isPlayingHere, hasStarted: self.isPlayingHere && !self.player.isPlaybackLoading)) {
                guard self.isPlayingHere || self.player.currentVideo?.videoId == self.short.videoId else { return }
                YouTubeWatchWebView.shared.liftCaptions(self.isPlayingHere ? ShortPageLayout.captionLift : nil)
            }
            .frame(width: layout.video.width, height: layout.video.height)
            .clipShape(.rect(cornerRadius: layout.isNarrowerThanPage ? 20 : 0))
            .overlay(alignment: .bottomTrailing) {
                ShortButtons(
                    short: self.short,
                    isPlayingHere: self.isPlayingHere,
                    showComments: self.showComments,
                    openPage: self.openPage
                )
                .padding(.trailing, ShortPageLayout.buttonsMargin)
                .padding(.bottom, 16 + layout.coveredBelow)
                .offset(x: layout.buttonsStandBeside ? ShortPageLayout.buttonSize + 2 * ShortPageLayout.buttonsMargin : 0)
            }
            .offset(y: layout.videoOffset)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The player has this short, here in the feed: not in the mini player, and not on a
    /// video's page lying over the feed. It plays on its page while a finger drags the page
    /// away, until the next page's short is started.
    private var isPlayingHere: Bool {
        self.player.currentVideo?.videoId == self.short.videoId
            && self.player.surfaceLocation == .inline
            && !self.router.isWatchPagePresented
    }

    /// It plays here, and has a picture to show.
    private var isRunningHere: Bool {
        self.isPlayingHere && self.player.isPlaying && !self.player.isPlaybackLoading
    }

    private var video: some View {
        ZStack {
            Color.black
            if self.isPlayingHere {
                YouTubeWatchSurfaceView(expectedVideoId: self.short.videoId)
                    .allowsHitTesting(self.pageTakesTouches)
            }
            // One still for the whole of the page's life, shown or not: a second one would
            // stand grey for the moment it takes to read the picture back.
            RemoteImage(url: self.short.thumbnailURL, targetSize: self.layout.video)
                .opacity(self.showsStill ? 1 : 0)
                .allowsHitTesting(false)
            self.notice
            ShortPlayMark()
                .opacity(self.showsPlayMark ? 1 : 0)
                // Late, so that it is not there for the moment between one short and the next,
                // or while a video only waits for more of itself; gone at once.
                .animation(self.showsPlayMark ? .easeOut(duration: 0.2).delay(0.4) : .easeOut(duration: 0.1), value: self.showsPlayMark)
            ShortCaption(
                short: self.short,
                viewModel: self.viewModel,
                keepsClearOfButtons: !self.layout.buttonsStandBeside,
                coveredBelow: self.layout.coveredBelow,
                showsProgress: self.isPlayingHere
            )
        }
        .animation(.easeOut(duration: 0.25), value: self.showsStill)
        .contentShape(.rect)
        // While YouTube's page has the touches (its ad, with its Skip button) a tap is its own.
        .gesture(self.pageTakesTouches ? nil : TapGesture().onEnded { self.tapped() })
        .accessibilityElement(children: .contain)
        .accessibilityLabel(self.short.title)
    }

    private func tapped() {
        if self.isPlayingHere {
            self.player.playPause()
        } else {
            self.start()
        }
    }

    // MARK: What is drawn over the video

    /// The still stands in for the video until its first picture is there. A short YouTube's
    /// page gave up loading (the player waits so long and no longer) stands paused without one:
    /// it keeps its still, under the play mark that starts it again.
    private var showsStill: Bool {
        guard self.isPlayingHere else { return true }
        if self.isWaitingForCookieAnswer || self.isShowingPageAd {
            return false
        }
        return self.player.isPlaybackLoading || self.refusal != nil || !self.hasStarted
    }

    /// Play, over a short that stands still: paused, or not started.
    private var showsPlayMark: Bool {
        guard self.isPlayingHere else { return self.isShown }
        return !self.player.isPlaying && !self.player.isPlaybackLoading
            && !self.isWaitingForCookieAnswer && !self.isShowingPageAd && self.refusal == nil
    }

    /// What YouTube's web player needs said, as on a video's page (`VideoPlayerView`).
    @ViewBuilder
    private var notice: some View {
        if self.isPlayingHere {
            if self.isWaitingForCookieAnswer {
                CookieQuestionNotice()
            } else if let refusal = self.refusal {
                RefusedVideoNotice(reason: refusal.reason)
                    .transition(.opacity)
            } else if self.isShowingPageAd {
                AdBadge()
                    .padding(.top, self.layout.topClearance)
            }
        }
    }

    private var isWeb: Bool {
        self.controller.engine == .web
    }

    private var isWaitingForCookieAnswer: Bool {
        self.isWeb && self.cookieChoice.isWaiting && !self.cookieChoice.isShowingQuestion
    }

    private var isShowingPageAd: Bool {
        self.isWeb && self.player.isShowingAd
    }

    /// YouTube's refusal of this short, when it gave one.
    private var refusal: MobilePlaybackController.Refusal? {
        guard self.isWeb, let refusal = self.controller.refusal, refusal.videoId == self.short.videoId,
              // A video that plays after all was not refused.
              !self.player.isPlaying
        else { return nil }
        return refusal
    }

    private var pageTakesTouches: Bool {
        self.isPlayingHere && self.isWeb && (self.isShowingPageAd || self.cookieChoice.isShowingQuestion)
    }
}

// MARK: - CaptionLift

/// When the web player is told again where its captions go.
private struct CaptionLift: Equatable {
    let isHere: Bool
    let hasStarted: Bool
}

// MARK: - ShortPlayMark

/// Play, in the middle of a short that stands still.
private struct ShortPlayMark: View {
    var body: some View {
        Image(systemName: "play.fill")
            .font(.system(size: 30, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: 76, height: 76)
            .glassEffect(.regular, in: .circle)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - ShortCaption

/// What a short says about itself, along its lower edge: whose it is, its title, how often it
/// was watched, and under that how far it has played.
private struct ShortCaption: View {
    @Environment(AppRouter.self) private var router
    @Environment(AuthService.self) private var authService

    let short: YouTubeVideo
    let viewModel: YouTubeShortsViewModel
    /// The buttons stand on the video, at this side.
    let keepsClearOfButtons: Bool
    let coveredBelow: CGFloat
    let showsProgress: Bool

    @State private var subscriptions = YouTubeChannelSubscriptions.shared

    /// The feed's cards name no channel; the short's watch page does, once it is in.
    private var channel: YouTubeChannel? {
        self.viewModel.channel(for: self.short)
    }

    private var channelId: String? {
        self.channel?.channelId ?? self.short.channelId
    }

    private var channelName: String? {
        self.channel?.name ?? self.short.channelName
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let name = self.channelName, !name.isEmpty {
                self.channelRow(name: name)
                    .transition(.opacity)
            }
            Text(self.short.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            // The feed's own count is the short one ("1.2M views"); the watch page spells it out.
            if let views = self.short.viewCountText ?? self.viewModel.details[self.short.videoId]?.viewCountText,
               !views.isEmpty
            {
                Text(views)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                    .lineLimit(1)
            }
        }
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, 14)
        .padding(.trailing, self.keepsClearOfButtons ? ShortPageLayout.buttonSize + 2 * ShortPageLayout.buttonsMargin : 14)
        .padding(.top, 48)
        .padding(.bottom, 16 + self.coveredBelow)
        .background {
            // What the text is read against, whatever the video shows there.
            LinearGradient(colors: [.clear, .black.opacity(0.7)], startPoint: .top, endPoint: .bottom)
                .allowsHitTesting(false)
        }
        .overlay(alignment: .bottom) {
            if self.showsProgress {
                ShortProgressLine()
                    .padding(.bottom, self.coveredBelow)
                    .transition(.opacity)
            }
        }
        .frame(maxHeight: .infinity, alignment: .bottom)
        // The channel comes in over the title, which stays where it is.
        .animation(.smooth(duration: 0.3), value: self.channelName)
        .animation(.easeOut(duration: 0.2), value: self.showsProgress)
    }

    private func channelRow(name: String) -> some View {
        HStack(spacing: 10) {
            Button {
                if let channelId = self.channelId {
                    self.router.open(.channel(id: channelId, name: name))
                }
            } label: {
                HStack(spacing: 8) {
                    if let url = self.channel?.thumbnailURL {
                        ChannelAvatar(url: url, size: 32)
                    }
                    Text(name)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.pressableRow)
            .disabled(self.channelId == nil)
            if self.authService.hasPersonalAccount, let channelId = self.channelId,
               let isSubscribed = self.subscriptions.isSubscribed(to: channelId)
            {
                SubscribeButton(isSubscribed: isSubscribed, channelName: name) {
                    await self.subscriptions.setSubscribed(!isSubscribed, channelId: channelId, client: self.viewModel.client)
                }
                .transition(.opacity)
            }
        }
    }
}

// MARK: - ShortProgressLine

/// How far the playing short has played, along the video's lower edge.
private struct ShortProgressLine: View {
    @Environment(YouTubePlayerService.self) private var player

    var body: some View {
        PlayerScrubber(
            progress: self.player.progress,
            duration: self.player.duration,
            buffered: 0,
            chapters: [],
            segments: [],
            isExpanded: false,
            scrubPosition: .constant(nil)
        ) { seconds in
            self.player.seek(to: seconds)
        }
        // The player says where it is a few times a second; the line moves between those.
        .animation(.linear(duration: 0.25), value: self.player.progress)
    }
}

// MARK: - ShortButtons

/// What can be done with a short, in a column at its side: rate it (for an account, while it is
/// the one that plays, since the rating is the player's), read its comments, share it, and in a
/// menu its own page, Watch Later and its link. Its channel is a tap on the channel's name.
private struct ShortButtons: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let short: YouTubeVideo
    let isPlayingHere: Bool
    let showComments: () -> Void
    let openPage: () -> Void

    private var ratesHere: Bool {
        self.authService.hasPersonalAccount && self.isPlayingHere
    }

    var body: some View {
        GlassEffectContainer(spacing: 14) {
            VStack(spacing: 14) {
                if self.ratesHere {
                    let rating = self.player.currentRating
                    Button {
                        Task { await self.player.toggleLike() }
                    } label: {
                        ShortButtonSymbol(systemImage: rating == .like ? "hand.thumbsup.fill" : "hand.thumbsup", isOn: rating == .like)
                    }
                    .accessibilityLabel(String(localized: "Like"))
                    .accessibilityAddTraits(rating == .like ? .isSelected : [])
                    .transition(.opacity)
                    Button {
                        Task { await self.player.toggleDislike() }
                    } label: {
                        ShortButtonSymbol(
                            systemImage: rating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                            isOn: rating == .dislike
                        )
                    }
                    .accessibilityLabel(String(localized: "Dislike"))
                    .accessibilityAddTraits(rating == .dislike ? .isSelected : [])
                    .transition(.opacity)
                }
                Button(action: self.showComments) {
                    ShortButtonSymbol(systemImage: "text.bubble")
                }
                .accessibilityLabel(String(localized: "Comments"))
                if let url = self.short.shareURL {
                    ShareLink(item: url) {
                        ShortButtonSymbol(systemImage: "square.and.arrow.up")
                    }
                    .accessibilityLabel(String(localized: "Share"))
                }
                Menu {
                    // The short's own page: its description, Add to Playlist, what plays next.
                    Button(String(localized: "Watch Page"), systemImage: "play.rectangle", action: self.openPage)
                    if self.authService.hasPersonalAccount {
                        Button(String(localized: "Add to Watch Later"), systemImage: "clock") {
                            Task { await YouTubeVideoActions.shared.saveToWatchLater(self.short) }
                        }
                    }
                    if let url = self.short.shareURL {
                        Button(String(localized: "Copy Link"), systemImage: "link") {
                            UIPasteboard.general.url = url
                            HapticService.toggle()
                        }
                    }
                } label: {
                    ShortButtonSymbol(systemImage: "ellipsis")
                }
                .accessibilityLabel(String(localized: "More"))
            }
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .animation(.snappy(duration: 0.25), value: self.ratesHere)
    }
}

// MARK: - ShortButtonSymbol

private struct ShortButtonSymbol: View {
    let systemImage: String
    var isOn = false

    var body: some View {
        Image(systemName: self.systemImage)
            .font(.system(size: 18, weight: .semibold))
            // White, and not the color a button gives its label: these stand on a video.
            .foregroundStyle(self.isOn ? AnyShapeStyle(PackageResourceLookup.brandAccent) : AnyShapeStyle(Color.white))
            .contentTransition(.symbolEffect(.replace))
            .frame(width: ShortPageLayout.buttonSize - 14, height: ShortPageLayout.buttonSize - 14)
    }
}

// MARK: - ShortsEndPage

/// The page after the last short: YouTube gave no more, and a new feed is a button away.
private struct ShortsEndPage: View {
    let refresh: () async -> Void

    @State private var isRefreshing = false

    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "rectangle.portrait.on.rectangle.portrait.angled")
                .font(.system(size: 44, weight: .light))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            Button {
                guard !self.isRefreshing else { return }
                self.isRefreshing = true
                Task {
                    await self.refresh()
                    self.isRefreshing = false
                }
            } label: {
                Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6)
            }
            .buttonStyle(.glassProminent)
            .disabled(self.isRefreshing)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
