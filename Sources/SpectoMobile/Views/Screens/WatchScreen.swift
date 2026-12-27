import SwiftUI

// MARK: - WatchScreen

/// A video's page: the player at the top edge of the screen, and under it the title, channel,
/// actions, chapters, description, comments and what plays next.
///
/// The page lies over the tabs (`WatchPage`) and has no navigation bar of its own; in a wide iPad
/// window the window's top bar is over it (`iPadWatchPageTopBar`), and the page is the Mac's
/// (`theater`). The player's own Minimize button and a drag down on the video put it away, and the
/// video goes on in the mini player.
struct WatchScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(WatchPageDrag.self) private var drag
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    let video: YouTubeVideo

    @State private var viewModel: YouTubeWatchViewModel?
    @State private var showsComments = false
    @State private var showsLiveChat = false
    @State private var miniPlayer = MiniPlayerGeometry.shared
    @State private var playerBarPlace = PlayerBarPlace.shared
    /// Where the video is on the theater page, which scrolls (`TheaterVideoFrame`).
    @State private var theaterVideo = TheaterVideoFrame()
    /// The theater page is scrolled to its top, where a drag down on the video puts the page away.
    @State private var isTheaterAtTop = true

    var body: some View {
        GeometryReader { proxy in
            // In a wide iPad window, the Mac's page (`theater`).
            let isTheater = self.playerBarPlace.hasPlayerBar
            let isWide = self.horizontalSizeClass == .regular && proxy.size.width >= 900
            let sideWidth = isWide && !isTheater ? min(420, proxy.size.width * 0.34) : 0
            let videoWidth = proxy.size.width - sideWidth
            let videoHeight = Self.videoHeight(width: videoWidth, pageHeight: proxy.size.height, isTheater: isTheater, isWide: isWide)
            // The video on its way into the mini player. Its place on the page is known
            // without measuring, the top left corner of the page, but on the theater page,
            // which scrolls it away from there.
            let pageCorner = CGRect(origin: proxy.frame(in: .global).origin, size: CGSize(width: videoWidth, height: videoHeight))
            let morph = MiniPlayerMorph(
                progress: self.drag.progress,
                source: isTheater && self.theaterVideo.frame.width > 1 ? self.theaterVideo.frame : pageCorner,
                target: self.miniPlayer.pictureFrame,
                screenHeight: proxy.size.height + proxy.safeAreaInsets.top + proxy.safeAreaInsets.bottom
            )
            Group {
                if isTheater {
                    self.theater(width: videoWidth, videoHeight: videoHeight, morph: morph)
                } else if isWide {
                    HStack(alignment: .top, spacing: 0) {
                        VStack(spacing: 0) {
                            self.playerArea(width: videoWidth, height: videoHeight, morph: morph)
                            ScrollView {
                                self.details(isWide: true)
                            }
                            .staysBehind(morph)
                        }
                        ScrollView {
                            VStack(alignment: .leading, spacing: 22) {
                                WatchQueue()
                                self.upNext
                            }
                            .padding(16)
                        }
                        .frame(width: sideWidth)
                        .staysBehind(morph)
                    }
                } else {
                    VStack(spacing: 0) {
                        self.playerArea(width: videoWidth, height: videoHeight, morph: morph)
                        ScrollView {
                            self.details(isWide: false)
                        }
                        .background(alignment: .top) {
                            AmbientGlow(url: self.video.thumbnailURL)
                        }
                        .staysBehind(morph)
                    }
                }
            }
            .background {
                Color(.systemBackground)
                    .ignoresSafeArea()
                    .staysBehind(morph)
            }
            // With no mini player on screen to go into, the page leaves whole.
            .offset(y: morph.slidesWhole ? morph.progress * morph.travel : 0)
        }
        .sheet(isPresented: self.$showsComments) {
            if let viewModel = self.viewModel {
                CommentsSheet(viewModel: viewModel)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
        }
        .sheet(isPresented: self.$showsLiveChat) {
            if let continuation = self.viewModel?.data.liveChatContinuation {
                LiveChatSheet(continuation: continuation, client: self.services.youtubeClient)
                    .presentationDetents([.medium, .large])
                    .presentationBackgroundInteraction(.enabled(upThrough: .medium))
            }
        }
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubeWatchViewModel(video: self.video, client: self.services.youtubeClient)
            }
            guard let viewModel = self.viewModel else { return }
            // Start the video first; the page's details arrive beside it.
            YouTubeWatchPlaybackLifecycle.presentSurface(
                video: self.video,
                player: self.player,
                usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore,
                data: viewModel.data
            )
            await viewModel.load()
            guard !Task.isCancelled else { return }
            YouTubeWatchPlaybackLifecycle.synchronizeLoadedData(
                videoId: self.video.videoId,
                player: self.player,
                data: viewModel.data
            )
            self.offerUpNext(viewModel.data)
        }
        // A reload of the video (a new sign-in, an answered cookie question) drops what the
        // player was told about it; tell it again.
        .onChange(of: self.player.chapters.isEmpty) { _, isEmpty in
            guard isEmpty, self.isCurrent, let viewModel = self.viewModel, !viewModel.data.chapters.isEmpty else { return }
            YouTubeWatchPlaybackLifecycle.synchronizeLoadedData(
                videoId: self.video.videoId,
                player: self.player,
                data: viewModel.data
            )
            self.offerUpNext(viewModel.data)
        }
        .onDisappear {
            // Where the video goes when the page does is `WatchPage`'s to say.
            self.viewModel?.cancel()
        }
    }

    private var title: String {
        self.viewModel?.data.videoTitle ?? self.video.title
    }

    /// The description's links open and its timestamps seek the video (`YouTubeLinkedText`), on
    /// the iPhone as on the Mac: up to the video's length while it's the one playing, none
    /// otherwise.
    private var descriptionLinkDuration: TimeInterval? {
        self.player.timestampLinkDuration(for: self.video.videoId)
    }

    /// Whether the player is on this page's video (and not on one a newer page started).
    private var isCurrent: Bool {
        self.player.currentVideo?.videoId == self.video.videoId
    }

    /// A chapter tapped: the video that plays goes there; one that hasn't started, or isn't the
    /// one playing, starts at it. The Mac's rules (`YouTubeWatchView.canSeekToChapter`): not a
    /// chapter of another video, and no seek while the video loads or shows an ad.
    private func go(to chapter: YouTubeChapter) {
        if let chapterVideoId = chapter.videoId, chapterVideoId != self.video.videoId {
            return
        }
        guard self.isCurrent else {
            self.player.play(
                video: self.video,
                usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore,
                startAt: chapter.startTime
            )
            return
        }
        // Only the web player says an ad is on, and nothing clears what it said when the app's
        // own player takes the video over: the ad holds a tap back in the web player alone.
        let isAdOn = MobilePlaybackController.shared.engine == .web && self.player.isShowingAd
        guard self.player.duration > 0, !self.player.isPlaybackLoading, !isAdOn else { return }
        self.player.seek(to: chapter.startTime)
    }

    // MARK: Player

    /// The video across `width`, at 16:9 or shorter (with black beside it) where that would be
    /// too tall: a phone held sideways. Put away, it shrinks towards the mini player's picture
    /// and what it leaves behind fades.
    private func playerArea(width: CGFloat, height: CGFloat, morph: MiniPlayerMorph, dragsPage: Bool = true) -> some View {
        ZStack(alignment: .topLeading) {
            // Where the video stands: black up to the top edge, behind the clock, like the
            // video itself. It stays behind when the video goes. In a wide iPad window it stops
            // at the window's top bar, which stands on the page as on every tab's.
            Color.black
                .ignoresSafeArea(edges: self.playerBarPlace.hasPlayerBar ? [] : .top)
                .standsUnderVideo(morph)
            VideoPlayerView(video: self.video, isFullScreen: false) {
                self.router.minimizeWatchPage()
            }
            .frame(width: width, height: height)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                // Not the nothing a page has before it is laid out: the mini player divides by it.
                if size.width > 1, size.height > 1 {
                    self.miniPlayer.videoSize = size
                }
            }
            .roundsIntoMiniPlayer(morph)
            .movesIntoMiniPlayer(morph)
        }
        .frame(width: width, height: height)
        // Over the page's text on its way down.
        .zIndex(1)
        // Anywhere on the video, whatever is drawn over it.
        .contentShape(.rect)
        .dragsWatchPageDown(travel: morph.travel, isEnabled: dragsPage)
    }

    /// The video's height on the page. Kept at 16:9 of the page's width, the video takes that
    /// whole width: a height cut shorter leaves the video narrower than the page, with black on
    /// either side.
    ///
    /// On iPad the video is always the page's full width: the theater page scrolls under it,
    /// and the other pages cut it only where it would be taller than the page itself. On
    /// iPhone the page keeps more than half of its height for the details, as before.
    private static func videoHeight(width: CGFloat, pageHeight: CGFloat, isTheater: Bool, isWide: Bool) -> CGFloat {
        let fullWidth = width * 9 / 16
        if isTheater {
            return fullWidth
        }
        if UIDevice.current.userInterfaceIdiom == .pad {
            return min(fullWidth, pageHeight)
        }
        return min(fullWidth, pageHeight * (isWide ? 0.7 : 0.55))
    }

    // MARK: Theater

    /// The column beside the details on the theater page, as wide as the Mac's.
    private static let theaterSideWidth: CGFloat = 360

    /// In a wide iPad window, the page as the Mac's: one page that scrolls, below the window's top
    /// bar, with the video across its whole width at the top, with square corners, and under it
    /// the title, channel, description and comments beside the queue and Up Next. Where the two
    /// don't fit side by side (the Mac's 400 points for the details), Up Next goes under them.
    ///
    /// The same in both orientations, so turning the iPad only resizes it. Dragged down, the
    /// video goes into the player bar from where it is, and only from the page's top: further
    /// down, the drag scrolls.
    private func theater(width: CGFloat, videoHeight: CGFloat, morph: MiniPlayerMorph) -> some View {
        ScrollView {
            VStack(spacing: 0) {
                self.playerArea(width: width, height: videoHeight, morph: morph, dragsPage: self.isTheaterAtTop)
                    .onGeometryChange(for: CGRect.self) { proxy in
                        proxy.frame(in: .global)
                    } action: { [theaterVideo = self.theaterVideo] frame in
                        theaterVideo.frame = frame
                    }
                Group {
                    if width >= 400 + 24 + Self.theaterSideWidth + 32 {
                        HStack(alignment: .top, spacing: 0) {
                            self.details(isWide: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            VStack(alignment: .leading, spacing: 22) {
                                WatchQueue()
                                self.upNext
                            }
                            .padding(16)
                            .frame(width: Self.theaterSideWidth)
                        }
                    } else {
                        self.details(isWide: false)
                    }
                }
                .staysBehind(morph)
            }
        }
        // The page's own drag has the finger: the page stays where it is under it.
        .scrollDisabled(self.drag.progress > 0)
        .onScrollGeometryChange(for: Bool.self) { geometry in
            geometry.contentOffset.y + geometry.contentInsets.top <= 1
        } action: { _, isAtTop in
            self.isTheaterAtTop = isAtTop
        }
    }

    // MARK: Details

    private func details(isWide: Bool) -> some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 6) {
                Text(self.title)
                    .font(.title3.weight(.semibold))
                    .lineLimit(3)
                let facts = [self.viewModel?.data.viewCountText ?? self.video.viewCountText,
                             self.viewModel?.data.publishedText ?? self.video.publishedText]
                    .compactMap(\.self)
                    .joined(separator: " · ")
                if !facts.isEmpty {
                    Text(facts)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            if let viewModel = self.viewModel {
                WatchChannelRow(video: self.video, viewModel: viewModel)
                WatchActions(video: self.video, isCurrent: self.isCurrent)
                // The player's chapters while it plays this video; the page's own before that,
                // as on the Mac, so they are listed before the video starts.
                let chapters = self.isCurrent && !self.player.chapters.isEmpty ? self.player.chapters : viewModel.data.chapters
                if !chapters.isEmpty {
                    WatchChapters(chapters: chapters, followsPlayer: self.isCurrent) { chapter in
                        self.go(to: chapter)
                    }
                }
                if viewModel.data.liveChatContinuation != nil {
                    LiveChatTeaser {
                        self.showsLiveChat = true
                    }
                    .transition(.opacity)
                }
                if let description = viewModel.data.descriptionText, !description.isEmpty {
                    ExpandableText(
                        title: String(localized: "Description"),
                        text: description,
                        linkDuration: self.descriptionLinkDuration
                    )
                }
                if isWide {
                    InlineWatchComments(viewModel: viewModel)
                } else {
                    CommentsTeaser(viewModel: viewModel) {
                        self.showsComments = true
                    }
                    WatchQueue()
                    self.upNext
                }
                if case let .error(error) = viewModel.loadingState {
                    PageStateView(state: .error(error), isEmpty: true) {
                        await viewModel.refresh()
                    } empty: {
                        EmptyView()
                    }
                }
            }
        }
        .padding(16)
        // The channel, the description and what plays next come in as they load, and what is
        // already there makes room for them, in a move.
        .animation(.smooth(duration: 0.3), value: self.viewModel?.loadingState)
    }

    /// What may play next is what Up Next lists: a video left out of the list is not played
    /// from it either.
    private func offerUpNext(_ data: WatchNextData) {
        guard self.player.currentVideo?.videoId == self.video.videoId else { return }
        self.player.setUpNext(data.related.forFeed)
    }

    @ViewBuilder
    private var upNext: some View {
        if let videos = self.viewModel?.data.related.forFeed, !videos.isEmpty {
            LazyVStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(String(localized: "Up Next"))
                        .font(.headline)
                    Spacer()
                    AutoplayToggle()
                }
                ForEach(videos) { video in
                    VideoRow(video: video)
                }
            }
        }
    }
}

// MARK: - TheaterVideoFrame

/// The video's place on the screen on the iPad's theater page, kept out of the page's state: it
/// changes with every step of a scroll, and a state would draw the page anew for each. Read when
/// the page is drawn for its drag, which nothing scrolls during.
private final class TheaterVideoFrame {
    var frame: CGRect = .zero
}

// MARK: - AmbientGlow

/// The video's colors, blurred, glowing from under the player into the top of the page.
private struct AmbientGlow: View {
    @Environment(\.colorScheme) private var colorScheme

    let url: URL?

    var body: some View {
        RemoteImage(url: self.url, targetSize: CGSize(width: 160, height: 90))
            .frame(height: 280)
            .blur(radius: 60)
            .opacity(self.colorScheme == .dark ? 0.5 : 0.3)
            .mask {
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

// MARK: - AutoplayToggle

private struct AutoplayToggle: View {
    @State private var settings = SettingsManager.shared

    var body: some View {
        Toggle(String(localized: "Autoplay"), isOn: self.$settings.youtubeAutoplayEnabled)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .toggleStyle(.switch)
            .controlSize(.small)
            .fixedSize()
    }
}

// MARK: - WatchChannelRow

private struct WatchChannelRow: View {
    @Environment(AppRouter.self) private var router
    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var player

    let video: YouTubeVideo
    let viewModel: YouTubeWatchViewModel

    @State private var playerBarPlace = PlayerBarPlace.shared

    var body: some View {
        let channel = self.viewModel.data.channel
        let collaborators = self.viewModel.data.collaborators
        if !collaborators.isEmpty {
            // Channels uploaded it together (the Mac's page lists even one, `YouTubeWatchView`):
            // each has its own page and Subscribe.
            WatchCollaboratorsRow(
                title: channel?.name ?? self.video.channelName ?? "",
                collaborators: collaborators,
                client: self.viewModel.client
            ) { collaborator in
                self.router.open(.channel(id: collaborator.channelId, name: collaborator.name))
            }
        } else {
            self.channelRow(channel)
        }
    }

    private func channelRow(_ channel: YouTubeChannel?) -> some View {
        HStack(spacing: 12) {
            Button {
                if let channelId = channel?.channelId ?? self.video.channelId {
                    self.router.open(.channel(id: channelId, name: channel?.name ?? self.video.channelName))
                }
            } label: {
                HStack(spacing: 12) {
                    ChannelAvatar(url: channel?.thumbnailURL, size: 40)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(channel?.name ?? self.video.channelName ?? "")
                            .font(.subheadline.weight(.semibold))
                            .lineLimit(1)
                        if let subscribers = channel?.subscriberCountText {
                            Text(subscribers)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            Spacer(minLength: 8)
            if self.authService.hasPersonalAccount, channel != nil, !self.isSubscribeOnBar {
                SubscribeButton(isSubscribed: self.viewModel.isSubscribed, channelName: channel?.name ?? self.video.channelName) {
                    await self.viewModel.toggleSubscribed()
                }
                .transition(.opacity)
            }
        }
        .animation(.snappy(duration: 0.25), value: self.isSubscribeOnBar)
    }

    /// The window's player bar has Subscribe while it plays this page's video, so the page
    /// leaves it to the bar (`PlayerBarPlace.shows`).
    private var isSubscribeOnBar: Bool {
        self.player.currentVideo?.videoId == self.video.videoId
            && (self.playerBarPlace.shows(.subscribe) || self.playerBarPlace.shows(.subscribeIcon))
    }
}

// MARK: - WatchChapters

/// The video's chapters in a row; a tap goes to one, and the one playing is marked.
///
/// Each has its picture only where the pictures differ. YouTube gives every chapter of a fresh
/// video or a stream the video's own picture, and a row of one picture three times over said
/// nothing and took a third of the screen (seen on an iPhone, 2026-12-10): there the chapters are
/// their time and title on a card.
private struct WatchChapters: View {
    @Environment(YouTubePlayerService.self) private var player

    let chapters: [YouTubeChapter]
    /// The player plays this page's video: the chapter it is in is marked and kept in sight.
    let followsPlayer: Bool
    let select: (YouTubeChapter) -> Void

    var body: some View {
        let chapters = self.chapters
        let current = self.followsPlayer ? chapters.last { $0.startTime <= self.player.progress } : nil
        let showsPictures = Set(chapters.compactMap(\.thumbnailURL)).count > 1
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "Chapters"))
                .font(.headline)
            ScrollViewReader { scroll in
                ScrollView(.horizontal) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(chapters) { chapter in
                            ChapterCard(chapter: chapter, isCurrent: chapter.id == current?.id, showsPicture: showsPictures) {
                                self.select(chapter)
                            }
                            .id(chapter.id)
                        }
                    }
                }
                .scrollIndicators(.hidden)
                .scrollClipDisabled()
                .onChange(of: current?.id) { _, id in
                    guard let id else { return }
                    withAnimation(.snappy) {
                        scroll.scrollTo(id, anchor: .leading)
                    }
                }
            }
        }
    }
}

// MARK: - ChapterCard

private struct ChapterCard: View {
    let chapter: YouTubeChapter
    let isCurrent: Bool
    let showsPicture: Bool
    let action: () -> Void

    private static let width: CGFloat = 150

    var body: some View {
        Button(action: self.action) {
            if self.showsPicture {
                VStack(alignment: .leading, spacing: 6) {
                    RemoteImage(url: self.chapter.thumbnailURL, targetSize: CGSize(width: Self.width, height: 84))
                        .frame(width: Self.width, height: 84)
                        .clipShape(.rect(cornerRadius: 10))
                        .overlay {
                            self.mark(cornerRadius: 10)
                        }
                    self.time
                    self.title
                }
                .frame(width: Self.width, alignment: .leading)
                .contentShape(.rect)
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    self.time
                    // Two lines kept for every title, so the cards of a row are one height.
                    self.title
                        .lineLimit(2, reservesSpace: true)
                }
                .padding(12)
                .frame(width: Self.width, alignment: .leading)
                .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 14))
                .overlay {
                    self.mark(cornerRadius: 14)
                }
                .contentShape(.rect(cornerRadius: 14))
            }
        }
        .buttonStyle(.pressable)
        .accessibilityAddTraits(self.isCurrent ? .isSelected : [])
    }

    private var time: some View {
        Text(self.chapter.timeText ?? PlaybackTime.text(self.chapter.startTime))
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(self.isCurrent ? AnyShapeStyle(PackageResourceLookup.brandAccent) : AnyShapeStyle(.secondary))
    }

    private var title: some View {
        Text(self.chapter.title)
            .font(.caption.weight(.medium))
            .lineLimit(2)
            .multilineTextAlignment(.leading)
    }

    /// The line around the chapter that is playing.
    private func mark(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .strokeBorder(PackageResourceLookup.brandAccent, lineWidth: self.isCurrent ? 2.5 : 0)
    }
}

// MARK: - WatchQueue

/// The videos queued with Play Next and Add to Queue; they play before anything related.
private struct WatchQueue: View {
    @Environment(YouTubePlayerService.self) private var player

    var body: some View {
        if !self.player.videoQueue.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text(String(localized: "Queue"))
                        .font(.headline)
                    Spacer()
                    Button(String(localized: "Clear Queue")) {
                        withAnimation(.snappy) {
                            self.player.clearQueue()
                        }
                    }
                    .font(.subheadline)
                }
                ForEach(Array(self.player.videoQueue.enumerated()), id: \.element.id) { index, video in
                    HStack(spacing: 8) {
                        Button {
                            self.player.playFromQueue(at: index)
                        } label: {
                            HStack(alignment: .top, spacing: 12) {
                                VideoThumbnail(video: video, cornerRadius: 10)
                                    .frame(width: 120)
                                VideoCaption(video: video, titleFont: .subheadline.weight(.medium))
                                Spacer(minLength: 0)
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        Button {
                            withAnimation(.snappy) {
                                self.player.removeFromQueue(atOffsets: IndexSet(integer: index))
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(String(localized: "Remove from Queue"))
                    }
                }
            }
        }
    }
}

// MARK: - ExpandableText

/// A long text that shows its first lines until it is tapped: a card like the comments' and the
/// live chat's, with a chevron that says which way it goes.
private struct ExpandableText: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AppRouter.self) private var router
    @Environment(AuthService.self) private var authService

    let title: String
    let text: String
    /// Unfolded, its links open and its timestamps up to this many seconds seek the video. Nil
    /// shows plain text.
    var linkDuration: TimeInterval?

    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Folded, the whole card unfolds it, so the text takes no touches of its own;
            // unfolded, the text can be selected, and the heading folds it.
            Button {
                self.toggle()
            } label: {
                HStack {
                    Text(self.title)
                        .font(.headline)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .rotationEffect(.degrees(self.isExpanded ? 180 : 0))
                        .accessibilityHidden(true)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityHint(self.isExpanded ? String(localized: "Show Less") : String(localized: "Show More"))
            if self.isExpanded {
                if let linkDuration = self.linkDuration {
                    Text(YouTubeLinkedText.attributed(self.text, duration: linkDuration))
                        .font(.subheadline)
                        .textSelection(.enabled)
                        .environment(\.openURL, OpenURLAction { url in
                            self.open(url)
                        })
                } else {
                    Text(self.text)
                        .font(.subheadline)
                        .textSelection(.enabled)
                }
            } else {
                Text(self.preview)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.5), in: .rect(cornerRadius: 16))
        .contentShape(.rect(cornerRadius: 16))
        .onTapGesture {
            guard !self.isExpanded else { return }
            self.toggle()
        }
    }

    /// The text as one paragraph, one space between its words, for the folded card to show the
    /// start of. Shown as written, an empty line among the first three took one of the three
    /// lines and stood as a hole at the foot of the card (seen on an iPhone, 2026-12-10). All of
    /// the text, so the card ends in an ellipsis wherever there is more, and VoiceOver reads
    /// what it read before.
    private var preview: String {
        self.text
            .split(whereSeparator: \.isWhitespace)
            .joined(separator: " ")
    }

    private func toggle() {
        withAnimation(.snappy) {
            self.isExpanded.toggle()
        }
    }

    /// A timestamp seeks the video, in whichever player plays it (`MobilePlaybackController`); a
    /// link to a YouTube video, channel or playlist opens it in the app, as a link from outside
    /// does (`AppRouter.open(url:)`); any other link leaves for the browser.
    private func open(_ url: URL) -> OpenURLAction.Result {
        if let seconds = YouTubeLinkedText.seekSeconds(from: url) {
            self.player.seek(to: seconds)
            return .handled
        }
        if URLHandler.parse(url) != nil {
            self.router.open(url: url, player: self.player, auth: self.authService)
            return .handled
        }
        return .systemAction
    }
}
