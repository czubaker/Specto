// swiftlint:disable file_length

import SwiftUI

// MARK: - YouTubeWatchView

/// Watch page for a YouTube video: the extracted video surface with native
/// controls, metadata, and the related list.
///
/// The surface is the singleton `YouTubeWatchWebView`, docked here while
/// this view owns it. Navigating away while playing hands the surface off
/// to the floating window (`YouTubeVideoWindowController`).
struct YouTubeWatchView: View {
    /// The comment being written and how many comments show (`YouTubeCommentsSection`).
    @State private var commentDraft = ""
    @State private var commentsReveal = ScrollRowReveal(initial: 6, step: 12)
    fileprivate static var brandAccent: Color {
        PackageResourceLookup.brandAccent
    }

    /// The page's gap to the window's left and right edges, below the video,
    /// which runs from edge to edge (`videoBand`).
    private static let pageInset: CGFloat = DetailContentLayout.horizontalInset
    /// The related rail's width beside the metadata.
    nonisolated static let sideColumnWidth: CGFloat = 360
    /// Narrower than this, the rail would squeeze the title, description and
    /// comments, so the page becomes one column: the rail below the title and
    /// description, above the comments (a narrow or tiled window).
    nonisolated static let sideBySideMinimumWidth: CGFloat = 400 + 24 + sideColumnWidth

    let video: YouTubeVideo

    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService
    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @Environment(YouTubeViewModelStore.self) private var youtubeStore: YouTubeViewModelStore?
    @State private var viewModel: YouTubeWatchViewModel
    /// The song's lyrics: Find Lyrics in the account menu looks them up, and
    /// the panel comes in once they're found.
    @State private var lyrics: YouTubeLyricsViewModel

    init(video: YouTubeVideo, client: any YouTubeClientProtocol) {
        self.video = video
        self._viewModel = State(
            initialValue: YouTubeWatchViewModel(video: video, client: client)
        )
        self._lyrics = State(
            initialValue: YouTubeLyricsViewModel(videoId: video.videoId, title: video.title, channelName: video.channelName)
        )
    }

    @State private var settings = SettingsManager.shared
    @State private var fullView = YouTubeFullView.shared
    @State private var isVideoControlsRegionOnScreen = true
    /// The window this page is in, for full view.
    @State private var hostWindow: NSWindow?
    /// This page, to full view: another watch page can take over the window.
    @State private var fullViewPage = UUID()
    /// How many comments and related videos the page has built so far.
    @State private var relatedReveal = ScrollRowReveal(initial: 8, step: 12)
    /// Whether the related rail goes below the metadata, in a narrow window.
    @State private var stacksSideColumn = false

    /// The ambient backdrop style to render: the user's chosen style, or `.off`
    /// when they've disabled the feature in Settings → YouTube.
    private var ambientStyle: AmbientBackdropStyle {
        self.settings.resolvedAmbientStyle
    }

    private var askAccountScope: YouTubeAskAccountScopeObservation {
        YouTubeAskAccountScopeObservation(
            authenticationGeneration: self.authService.accountIdentityGeneration,
            hasPersonalAccount: self.authService.hasPersonalAccount,
            accountScopeID: self.accountService.currentAccountScopeID,
            isPrimaryAccount: self.accountService.currentAccount?.isPrimary,
            verifiedIdentitySequence: self.accountService.verifiedIdentitySequence
        )
    }

    var body: some View {
        ScrollViewReader { scrollProxy in
            self.page
                // Full view's bar is the screen's: at its bottom, over the
                // video and over the page scrolled up under it.
                .youtubeInlineVideoControls(isEnabled: self.showsControlsOverFullView)
                // Full view opens on the video, wherever the page was scrolled.
                .onChange(of: self.isFullView) { _, isFullView in
                    if isFullView {
                        scrollProxy.scrollTo(Self.videoScrollID, anchor: .top)
                    }
                }
        }
    }

    private var page: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                self.videoSurface
                    .id(Self.videoScrollID)
                    .onGeometryChange(for: Bool.self) { [bottomInset = self.bottomPlayerBarHeight] proxy in
                        YouTubeInlineControlsVisibility.isControlsRegionVisible(
                            videoSize: proxy.size,
                            visibleBounds: proxy.bounds(of: .scrollView),
                            bottomInset: bottomInset
                        )
                    } action: { isVisible in
                        self.isVideoControlsRegionOnScreen = isVisible
                    }

                // Below the video: title/metadata + chapters/comments down the
                // left, the related rail down the right; in a narrow window,
                // one column with the rail before the comments. In full view
                // it's below the screen, and comes up as the page scrolls.
                // Each part shows unless the user hid it (Customize Watch Page).
                let columns = self.stacksSideColumn
                    ? AnyLayout(VStackLayout(alignment: .leading, spacing: 24))
                    : AnyLayout(HStackLayout(alignment: .top, spacing: 24))
                columns {
                    let showsMetadata = self.showsMetadata
                    let showsChapters = self.shows(.chapters) && !self.viewModel.data.chapters.isEmpty
                    let liveChat = self.liveChat
                    let showsLyrics = self.lyricsAvailable && self.lyrics.showsPanel
                    let showsSideColumn = liveChat != nil || showsLyrics || self.shows(.related)
                    VStack(alignment: .leading, spacing: 16) {
                        if showsMetadata {
                            self.metadataSection
                        }

                        if self.shows(.videoDescription), let description = self.descriptionText {
                            YouTubeWatchDescription(text: description, linkDuration: self.youtubePlayer.timestampLinkDuration(for: self.video.videoId))
                        }

                        if self.showsSummary {
                            YouTubeVideoSummaryCard(
                                videoId: self.video.videoId,
                                title: self.viewModel.data.videoTitle ?? self.video.title,
                                client: self.viewModel.client
                            )
                            .id(self.video.videoId)
                        }

                        if showsChapters {
                            if showsMetadata {
                                Divider()
                            }

                            self.chaptersSection
                        }

                        // Beside the rail, comments end this column; below
                        // it they come last, as on YouTube's narrow page, so
                        // their endless pages don't push the rail out of reach.
                        if self.shows(.comments), !self.stacksSideColumn {
                            if showsMetadata || showsChapters {
                                Divider()
                            }

                            YouTubeCommentsSection(
                                viewModel: self.viewModel,
                                commentDraft: self.$commentDraft,
                                commentsReveal: self.$commentsReveal
                            )
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if showsSideColumn {
                        VStack(alignment: .leading, spacing: 16) {
                            if let liveChat {
                                YouTubeLiveChatPanel(
                                    continuation: liveChat,
                                    client: self.viewModel.client,
                                    allowsPosting: self.hasPersonalAccount
                                )
                            }
                            if showsLyrics {
                                YouTubeLyricsPanel(model: self.lyrics)
                                    .id(self.video.videoId)
                                    .transition(.opacity)
                            }
                            if self.shows(.related) {
                                self.relatedColumn
                            }
                        }
                        .frame(width: self.stacksSideColumn ? nil : Self.sideColumnWidth)
                        .frame(maxWidth: self.stacksSideColumn ? .infinity : nil, alignment: .leading)
                    }

                    if self.shows(.comments), self.stacksSideColumn {
                        VStack(alignment: .leading, spacing: 16) {
                            if showsMetadata || showsChapters || showsSideColumn {
                                Divider()
                            }
                            YouTubeCommentsSection(
                                viewModel: self.viewModel,
                                commentDraft: self.$commentDraft,
                                commentsReveal: self.$commentsReveal
                            )
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .onGeometryChange(for: Bool.self) { proxy in
                    proxy.size.width < Self.sideBySideMinimumWidth
                } action: { stacks in
                    self.stacksSideColumn = stacks
                }
                .padding(.horizontal, Self.pageInset)
            }
            // The video starts at the toolbar's bottom edge, as on the iPad
            // under its top bar, and in full view at the top of the screen.
            // In full view the end of the page scrolls up above the bar.
            .padding(.bottom, self.isFullView ? 20 + YouTubeInlineControlsVisibility.controlsRegionHeight : 20)
        }
        // Full view hides the toolbar until the pointer reaches the top, so
        // the video takes the space it keeps, and the screen shows no
        // scroller beside it.
        .ignoresSafeArea(.container, edges: self.isFullView ? .top : [])
        .scrollIndicators(self.isFullView ? .never : .automatic)
        .disabled(self.viewModel.ask.isExpanded)
        // PROTOTYPE: full-bleed ambient color behind the page. `.ignoresSafeArea`
        // (inside the modifier) lets it bleed under the bottom player-bar inset,
        // so the bar's Liquid Glass capsule refracts the live color.
        .background {
            YouTubeWatchAmbientBackdrop(video: self.video, style: self.ambientStyle)
        }
        // The in-page metadata shows the title; keep the bar clean.
        .navigationTitle(String(localized: ""))
        // Let the ambient reach under the nav bar, like the other accent pages.
        .toolbarBackgroundVisibility(.hidden, for: .automatic)
        // The window shows the Ask button beside Search, and Find Lyrics in
        // the account menu, while this page is on top of the stack.
        .onAppear {
            self.lyrics.durationProvider = { [youtubePlayer, video] in
                Self.lyricsDuration(of: video, player: youtubePlayer)
            }
            self.youtubeStore?.registerWatchPage(
                .init(videoId: self.video.videoId, ask: self.viewModel.ask, lyrics: self.lyrics)
            )
        }
        .onDisappear {
            self.lyrics.cancel()
            self.youtubeStore?.unregisterWatchPage(ask: self.viewModel.ask)
        }
        // Full view is for this page's window while it shows the playing
        // video; leaving the page leaves full view.
        .background {
            HostWindowReader { window in
                self.hostWindow = window
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
        .onChange(of: FullViewHost(window: self.hostWindow, presentsLiveSurface: self.presentsLiveSurface), initial: true) {
            self.updateFullViewRegistration()
        }
        // Back on this page after another watch page had the window.
        .onAppear {
            self.updateFullViewRegistration()
        }
        .onDisappear {
            self.fullView.unregister(page: self.fullViewPage)
        }
        // Escape, or Cancel from accessibility, leaves full view.
        .onExitCommand {
            if self.isFullView {
                self.fullView.exit()
            }
        }
        .onChange(of: self.lyricsAvailable, initial: true) { _, available in
            self.lyrics.isAvailable = available
        }
        .onChange(of: self.lyricsQueryKey, initial: true) {
            self.lyrics.updateQuery(
                title: self.viewModel.data.videoTitle ?? self.video.title,
                channelName: self.viewModel.data.channel?.name ?? self.video.channelName
            )
        }
        // With Find Lyrics Automatically on (Settings), looks up by itself
        // once the video's length is known, so the length check can turn
        // away songs that aren't this video.
        .task(id: "\(self.settings.youtubeLyricsAutoFind)|\(self.lyricsAvailable)|\(self.lyricsDurationKnown)") {
            if self.settings.youtubeLyricsAutoFind, self.lyricsAvailable, self.lyrics.state == .idle,
               let duration = Self.lyricsDuration(of: self.video, player: self.youtubePlayer)
            {
                self.lyrics.find(duration: duration)
            }
        }
        .animation(AppAnimation.standard, value: self.lyrics.showsPanel)
        .overlay(alignment: .top) {
            if let notice = self.lyrics.notice {
                ToastView(message: notice) {
                    self.lyrics.clearNotice()
                }
                .padding(.top, 12)
                .task(id: notice) {
                    // A newer notice cancels this one's timer; it keeps its own.
                    guard await (try? Task.sleep(for: .seconds(4))) != nil, self.lyrics.notice == notice else { return }
                    self.lyrics.clearNotice()
                }
            }
        }
        .overlay {
            YouTubeAskFloatingOverlay(
                viewModel: self.viewModel.ask,
                playerOffsetMilliseconds: self.askPlayerOffset
            )
        }
        .youtubeAskAccessibilityAnnouncements(viewModel: self.viewModel.ask)
        .task {
            self.startOrAdoptPlayback()
        }
        // Subscribing here, on the player bar, or anywhere else brings the
        // bell in beside Subscribe once YouTube has it.
        .task(id: self.viewModel.subscriptionChangeCount) {
            await self.viewModel.reloadNotificationPreference()
        }
        .task(id: self.askAccountScope) {
            let accountScope = self.askAccountScope
            await self.viewModel.load(accountScope: accountScope)
            YouTubeWatchPlaybackLifecycle.synchronizeLoadedData(
                videoId: self.video.videoId,
                player: self.youtubePlayer,
                data: self.viewModel.data
            )
        }
        // Reloads the page and the player itself, which picks up where it was.
        .youtubePageRefreshable {
            if self.youtubePlayer.currentVideo?.videoId == self.video.videoId {
                self.youtubePlayer.reloadCurrentVideo()
            }
            await self.viewModel.refresh()
            // A newer request, or leaving the page, cancelled this reload.
            guard !Task.isCancelled else { return }
            YouTubeWatchPlaybackLifecycle.synchronizeLoadedData(
                videoId: self.video.videoId,
                player: self.youtubePlayer,
                data: self.viewModel.data
            )
        }
        .onDisappear {
            self.viewModel.cancel()
            self.youtubePlayer.inlineSurfaceWillDisappear(videoId: self.video.videoId)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .youtubePlayerBarInset(isHidden: self.hidesBottomPlayerBar)
    }

    // MARK: - Video Surface

    /// Whether this view currently presents the live playback surface.
    private var presentsLiveSurface: Bool {
        self.youtubePlayer.currentVideo?.videoId == self.video.videoId
            && self.youtubePlayer.surfaceLocation == .inline
    }

    /// Whether the player controls sit on the docked video instead of the
    /// bottom bar (Settings → YouTube → Show Controls on Video). Only while the
    /// strip they occupy is on screen: scrolled down to the comments, or with a
    /// tall video's bottom edge below the fold, the bottom bar takes them back
    /// so exactly one bar is reachable at a time. Ask Gemini disables and
    /// covers the page, so the bottom bar (outside both) takes over while it's
    /// open.
    private var showsControlsOnVideo: Bool {
        self.settings.showYouTubeControlsOnVideo
            && !self.isFullView
            && self.presentsLiveSurface
            && self.isVideoControlsRegionOnScreen
            && !self.viewModel.ask.isExpanded
    }

    /// Whether the player controls sit at the bottom of the screen in full
    /// view, wherever the page is scrolled: handing them from the video to
    /// the window's bar as the video scrolled away made the bar jump. Ask
    /// Gemini disables and covers the page, so the window's bar takes over
    /// while it's open.
    private var showsControlsOverFullView: Bool {
        self.isFullView && !self.viewModel.ask.isExpanded
    }

    /// Whether the window's bottom bar gives way to controls on the video or
    /// over full view.
    private var hidesBottomPlayerBar: Bool {
        self.showsControlsOnVideo || self.showsControlsOverFullView
    }

    /// Height of the bottom bar inset while it is shown.
    private var bottomPlayerBarHeight: CGFloat {
        self.hidesBottomPlayerBar ? 0 : YouTubeInlineControlsVisibility.controlsRegionHeight
    }

    /// Whether this view's video is currently playing in the floating window.
    private var playsInFloatingWindow: Bool {
        self.youtubePlayer.currentVideo?.videoId == self.video.videoId
            && self.youtubePlayer.surfaceLocation == .floating
    }

    @ViewBuilder
    private var videoSurface: some View {
        if self.presentsLiveSurface, self.isFullView {
            // The screen, black around the video; the bar sits at the
            // screen's bottom, over the page (`body`).
            // Only its height comes from the screen: sizing the width to the
            // scroll view as well fed the scroller's width back into the
            // layout, and the page grew wider on every pass.
            ZStack {
                Color.black
                self.liveSurface
            }
            .frame(maxWidth: .infinity)
            .containerRelativeFrame(.vertical)
        } else if self.presentsLiveSurface {
            // Clean video surface — playback is controlled from the Liquid
            // Glass player bar, at the bottom of the window or on the video,
            // which shows it wherever the pointer moves over the band.
            self.videoBand {
                self.liveSurface
            }
            .youtubeInlineVideoControls(isEnabled: self.showsControlsOnVideo)
        } else if self.playsInFloatingWindow {
            // Native PiP-style placeholder while the video plays in the
            // pop-out window.
            self.videoBand {
                Color.black
                    .overlay {
                        VStack(spacing: 12) {
                            Image(systemName: "pip.exit")
                                .font(.system(size: 40))
                                .foregroundStyle(.white.opacity(0.7))
                            Text("This video is playing in the pop-out player.", comment: "Watch view placeholder while popped out")
                                .font(.callout)
                                .foregroundStyle(.white.opacity(0.7))
                            Button {
                                self.youtubePlayer.dockInline()
                            } label: {
                                Text("Move Video Here", comment: "Button that docks the popped-out video back inline")
                                    .font(.system(size: 12, weight: .semibold))
                            }
                            .compatGlassButton()
                            .tint(.white)
                            .accessibilityIdentifier(AccessibilityID.YouTubeContent.watchMoveHere)
                        }
                        // Over the black plate, in either appearance.
                        .environment(\.colorScheme, .dark)
                    }
            }
            .accessibilityIdentifier(AccessibilityID.YouTubeContent.watchSurface)
        } else {
            Button {
                self.startOrAdoptPlayback()
            } label: {
                self.videoBand {
                    CachedAsyncImage(
                        url: self.video.thumbnailURL,
                        targetSize: CGSize(width: 1280, height: 720)
                    ) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        Rectangle().fill(.black)
                    }
                    .overlay {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 56))
                            .foregroundStyle(.white.opacity(0.9))
                            .shadow(radius: 8)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(String(localized: "Play video"))
            .accessibilityIdentifier(AccessibilityID.YouTubeContent.watchSurface)
        }
    }

    /// The video across the page, from the window's left edge to its right,
    /// with square corners, as on the iPad (`WatchScreen.theater`): 16:9 at
    /// the page's full width, in any window (`YouTubeWatchVideoBand`).
    private func videoBand(@ViewBuilder _ content: () -> some View) -> some View {
        YouTubeWatchVideoBand {
            ZStack {
                Color.black
                content()
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .clipped()
            }
        }
    }

    /// Starts playback of this view's video, or adopts the surface if this
    /// video is already playing (e.g. docking back from the floating window).
    private func startOrAdoptPlayback(startAt: Double? = nil) {
        YouTubeWatchPlaybackLifecycle.presentSurface(
            video: self.video,
            player: self.youtubePlayer,
            usesCookieFreeDataStore: self.authService.shouldUseCookieFreePlaybackDataStore,
            startAt: startAt,
            data: self.viewModel.data
        )
    }

    // MARK: - Metadata

    /// Whether the user's watch page layout shows `element`, given what the
    /// player bar shows.
    private var liveChat: String? {
        self.shows(.liveChat) ? self.viewModel.data.liveChatContinuation : nil
    }

    /// Whether this video can show lyrics: they're on in the page's layout,
    /// and it's neither live nor showing a live chat.
    private var lyricsAvailable: Bool {
        self.shows(.lyrics) && !self.video.isLive && self.liveChat == nil
    }

    private var lyricsQueryKey: String {
        "\(self.viewModel.data.videoTitle ?? self.video.title)|\(self.viewModel.data.channel?.name ?? self.video.channelName ?? "")"
    }

    private var lyricsDurationKnown: Bool {
        (self.youtubePlayer.currentVideo?.videoId == self.video.videoId && self.youtubePlayer.isDurationKnown)
            || self.video.lengthText.flatMap(YouTubeLyricsPanel.seconds(fromLength:)) != nil
    }

    /// The video's length, so a song of another length isn't taken for it:
    /// the player's while it plays this video, else the listed one.
    static func lyricsDuration(of video: YouTubeVideo, player: YouTubePlayerService) -> TimeInterval? {
        if player.currentVideo?.videoId == video.videoId, player.duration > 0 {
            return player.duration
        }
        return video.lengthText.flatMap(YouTubeLyricsPanel.seconds(fromLength:))
    }

    private func shows(_ element: YouTubeWatchPageElement) -> Bool {
        self.settings.youtubeWatchPage.shows(
            element,
            playerBar: self.settings.youtubePlayerBar,
            details: self.settings.youtubePlayerBarDetails
        )
    }

    private var showsMetadata: Bool {
        [YouTubeWatchPageElement.title, .views, .date, .channel, .subscriberCount, .subscribeButton].contains(where: self.shows)
    }

    private var metadataSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            if self.shows(.title) {
                Text(self.viewModel.data.videoTitle ?? self.video.title)
                    .font(.title2.bold())
                    .lineLimit(3)
            }

            let meta = [
                self.shows(.views) ? self.viewModel.data.viewCountText ?? self.video.viewCountText : nil,
                self.shows(.date) ? self.viewModel.data.publishedText ?? self.video.publishedText : nil,
            ].compactMap(\.self)
            if !meta.isEmpty {
                Text(meta.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            if let channel = self.viewModel.data.channel {
                self.channelRow(channel)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
        .contextMenu {
            Button(String(localized: "Customize Watch Page…")) {
                PlayerBarCustomization.shared.presentWatchPage()
            }
        }
    }

    /// The channel's avatar and name, its subscriber count, and Subscribe,
    /// each shown unless the layout hides it.
    @ViewBuilder
    private func channelRow(_ channel: YouTubeChannel) -> some View {
        let showsChannel = self.shows(.channel)
        let showsSubscribers = self.shows(.subscriberCount)
        // The Guest subscribes on this Mac (ADR-0069).
        let showsSubscribe = self.shows(.subscribeButton) && self.authService.hasLibrary
        if !self.viewModel.data.collaborators.isEmpty, showsChannel || showsSubscribe {
            YouTubeWatchCollaborators(
                title: channel.name,
                collaborators: self.viewModel.data.collaborators,
                showsChannels: showsChannel,
                showsSubscribers: showsSubscribers,
                allowsSubscribing: showsSubscribe,
                client: self.viewModel.client
            ) { channelId in
                YouTubePageRefresh.shared.store?.navigationPath.append(YouTubeRoute.channel(channelId: channelId))
            }
        } else if showsChannel || (showsSubscribers && channel.subscriberCountText != nil) || showsSubscribe {
            YouTubeWatchChannelRow {
                if showsChannel {
                    YouTubeWatchChannelInfo(channel: channel, showsSubscribers: showsSubscribers)
                } else if showsSubscribers, let subscriberCountText = channel.subscriberCountText {
                    Text(subscriberCountText)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            } actions: {
                if showsSubscribe {
                    // On Subscribe's inner side, so Subscribe keeps the row's end.
                    if let preference = self.viewModel.notificationPreference {
                        YouTubeNotificationBell(preference: preference) { option in
                            Task { await self.viewModel.setNotificationPreference(option) }
                        }
                    }
                    self.subscribeButton
                }
            }
        }
    }

    private var subscribeButton: some View {
        Button {
            Task {
                await self.viewModel.toggleSubscribed()
            }
        } label: {
            Text(
                self.viewModel.isSubscribed
                    ? String(localized: "Subscribed")
                    : String(localized: "Subscribe")
            )
            // The channel page's Subscribe is the same: 13 pt, 16 to the sides, 36 high.
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(self.viewModel.isSubscribed ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
            .padding(.horizontal, 16)
            // Same height as the avatar / name + subscriber-count block.
            .frame(height: 36)
            .compatGlass(
                interactive: true,
                tint: self.viewModel.isSubscribed ? nil : Self.brandAccent,
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.subscribeButton)
    }

    // MARK: - Chapters

    private var chaptersSection: some View {
        YouTubeChaptersSection(
            chapters: self.viewModel.data.chapters,
            activeChapterID: self.activeChapterID,
            canSeekToChapter: self.canSeekToChapter,
            seekToChapter: self.seekToChapter
        )
    }

    private func seekToChapter(_ chapter: YouTubeChapter) {
        guard self.canSeekToChapter(chapter) else { return }
        if self.youtubePlayer.currentVideo?.videoId != self.video.videoId {
            self.startOrAdoptPlayback(startAt: chapter.startTime)
            return
        }
        self.youtubePlayer.seek(to: chapter.startTime)
    }

    private func canSeekToChapter(_ chapter: YouTubeChapter) -> Bool {
        if let chapterVideoId = chapter.videoId, chapterVideoId != self.video.videoId {
            return false
        }
        guard self.youtubePlayer.currentVideo?.videoId == self.video.videoId else {
            return true
        }
        return self.youtubePlayer.isDurationKnown
            && !self.youtubePlayer.isPlaybackLoading
            && !self.youtubePlayer.isShowingAd
    }

    private func activeChapterID() -> YouTubeChapter.ID? {
        guard self.youtubePlayer.currentVideo?.videoId == self.video.videoId else { return nil }
        return YouTubeChaptersSection.activeChapter(in: self.viewModel.data.chapters, at: self.youtubePlayer.progress)?.id
    }

    /// Apple Intelligence's summary, offered for videos with captions to read:
    /// not for a stream that is live.
    private var showsSummary: Bool {
        self.shows(.summary)
            && YouTubeVideoSummaryViewModel.isAvailable
            && !self.video.isLive
            && self.viewModel.data.liveChatContinuation == nil
    }

    /// The video's description, when it has one.
    private var descriptionText: String? {
        let text = self.viewModel.data.descriptionText?.trimmingCharacters(in: .whitespacesAndNewlines)
        return text?.isEmpty == false ? text : nil
    }

    /// The position an Ask question is about. Only sending one reads it: a body that
    /// did would follow playback.
    private func askPlayerOffset() -> Int64 {
        guard self.youtubePlayer.currentVideo?.videoId == self.video.videoId else { return 0 }
        return YouTubeAskPlayerOffset.milliseconds(for: self.youtubePlayer.progress)
    }

    private var hasPersonalAccount: Bool {
        self.authService.hasPersonalAccount
    }
}

// MARK: - YouTubeCommentsSection

/// A video's comments: the composer, the threads with their replies, and more on request. The
/// watch page shows them under the video; the Shorts pager beside a short (ADR-0084).
struct YouTubeCommentsSection: View {
    let viewModel: YouTubeWatchViewModel

    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService

    /// Owned by the page: the watch page shows the section in either of two layouts, and
    /// a draft or the comments shown stay across a switch between them.
    @Binding var commentDraft: String
    @Binding var commentsReveal: ScrollRowReveal

    var body: some View {
        self.commentsSection
    }

    private var hasPersonalAccount: Bool {
        self.authService.hasPersonalAccount
    }

    private var commentsSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Comments", comment: "Comments section header")
                .font(.title3.bold())

            self.commentComposer

            if self.viewModel.comments.isEmpty, !self.viewModel.isLoadingComments {
                Text("No comments yet.", comment: "Empty comments section")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(self.viewModel.comments.prefix(self.commentsReveal.count)) { comment in
                        CommentThread(
                            comment: comment,
                            viewModel: self.viewModel,
                            allowsActions: self.hasPersonalAccount,
                            replyAuthor: self.replyAuthor
                        )
                    }
                }
                .revealsRowsOnScroll(self.$commentsReveal, of: self.viewModel.comments.count)
            }

            if self.viewModel.isLoadingComments {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity)
            } else if self.viewModel.canLoadMoreComments {
                Button {
                    Task {
                        await self.viewModel.loadMoreComments()
                    }
                } label: {
                    Text("Show more comments", comment: "Load more comments button")
                        .font(.system(size: 12, weight: .semibold))
                }
                .compatGlassButton()
            }
        }
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.commentsSection)
    }

    private var commentComposer: some View {
        HStack(spacing: 10) {
            TextField(
                self.hasPersonalAccount && self.viewModel.canComment
                    ? String(localized: "Add a comment…")
                    : String(localized: "Sign in to comment"),
                text: self.$commentDraft
            )
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .frame(height: 30)
            .background(.quaternary.opacity(0.5), in: Capsule())
            .disabled(!self.hasPersonalAccount || !self.viewModel.canComment)
            .onSubmit {
                self.submitComment()
            }
            .accessibilityIdentifier(AccessibilityID.YouTubeContent.commentField)

            Button {
                self.submitComment()
            } label: {
                Group {
                    if self.viewModel.isPostingComment {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .frame(width: 30, height: 30)
                .foregroundStyle(self.hasCommentDraft ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .compatGlass(
                    interactive: true,
                    tint: self.hasCommentDraft && self.viewModel.canComment ? YouTubeWatchView.brandAccent : nil,
                    in: Circle()
                )
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(
                !self.hasPersonalAccount
                    || !self.viewModel.canComment
                    || self.viewModel.isPostingComment
                    || self.commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
            .accessibilityLabel(String(localized: "Post comment"))
            .accessibilityIdentifier(AccessibilityID.YouTubeContent.commentPostButton)
        }
    }

    /// The signed-in account as replies show it: by handle, like YouTube's
    /// own comments, and its avatar.
    private var replyAuthor: (name: String, avatarURL: URL?)? {
        self.accountService.currentAccount.map { account in
            (name: account.handle ?? account.name, avatarURL: account.thumbnailURL)
        }
    }

    /// Whether the composer holds postable text (drives the send accent).
    private var hasCommentDraft: Bool {
        !self.commentDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submitComment() {
        let draft = self.commentDraft
        Task {
            if await self.viewModel.postComment(text: draft) {
                self.commentDraft = ""
            }
        }
    }
}

// MARK: - YouTubeWatchView Related Column

extension YouTubeWatchView {
    private var relatedColumn: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text("Related", comment: "Related videos section header")
                    .font(.title3.bold())
                Spacer(minLength: 12)
                // Like YouTube's switch over its Up Next list.
                Toggle(isOn: self.$settings.youtubeAutoplayEnabled) {
                    Text("Autoplay", comment: "Toggle: play the next related video when one ends")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.secondary)
                }
                .toggleStyle(.switch)
                .controlSize(.mini)
                .fixedSize()
                .help(String(localized: "When a video ends, count down and play the next related video."))
            }

            switch self.viewModel.loadingState {
            case .idle, .loading:
                ForEach(0 ..< 5, id: \.self) { _ in
                    HStack(alignment: .top, spacing: 12) {
                        SkeletonView.rectangle(cornerRadius: CornerRadius.medium)
                            .frame(width: 140, height: 79)
                        VStack(alignment: .leading, spacing: 6) {
                            SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                                .frame(width: 160, height: 12)
                            SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                                .frame(width: 100, height: 10)
                        }
                        Spacer(minLength: 0)
                    }
                }
            case let .error(error):
                Text(error.message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            case .loaded, .loadingMore:
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(self.viewModel.data.related.prefix(self.relatedReveal.count)) { related in
                        // The highlight reaches past the row to round
                        // concentric with its thumbnail (as in Search).
                        NavigationLink(value: YouTubeRoute.watch(related)) {
                            RelatedVideoRow(video: related)
                                .padding(CornerRadius.videoRowHighlightInset)
                        }
                        .buttonStyle(.interactiveRow(cornerRadius: CornerRadius.large))
                        .youtubeVideoContextMenu(for: related)
                        .padding(-CornerRadius.videoRowHighlightInset)
                    }
                }
                .revealsRowsOnScroll(self.$relatedReveal, of: self.viewModel.data.related.count)
            }
        }
    }
}

// MARK: - YouTubeWatchAmbientBackdrop

/// The watch page's ambient backdrop, following playback. A view of its own,
/// so the playback position it reads redraws the backdrop and not the page.
private struct YouTubeWatchAmbientBackdrop: View {
    let video: YouTubeVideo
    let style: AmbientBackdropStyle

    @Environment(YouTubePlayerService.self) private var youtubePlayer

    var body: some View {
        AmbientVideoBackdrop(
            videoId: self.video.videoId,
            thumbnailURL: self.video.thumbnailURL,
            style: self.style,
            liveFraction: self.liveFraction,
            storyboardSpec: self.isPlayingThisVideo ? self.youtubePlayer.storyboardSpec : nil
        )
        .ignoresSafeArea()
    }

    /// Only this page's video tints it: a previous video's position and
    /// storyboard never reach a newly opened page.
    private var isPlayingThisVideo: Bool {
        self.youtubePlayer.currentVideo?.videoId == self.video.videoId
    }

    /// 0…1 playback position for the `.live` storyboard crossfade; `nil`
    /// until the duration is known, and in the other styles, which don't
    /// follow playback.
    private var liveFraction: Double? {
        guard self.style == .live, self.isPlayingThisVideo, self.youtubePlayer.duration > 0 else { return nil }
        return min(max(self.youtubePlayer.progress / self.youtubePlayer.duration, 0), 1)
    }
}

// MARK: - CommentThread

/// A comment with its action row (like/dislike, reply, replies), the reply
/// field when the comment or one of its replies is being replied to, and,
/// when expanded, its indented reply thread.
private struct CommentThread: View {
    let comment: YouTubeComment
    let viewModel: YouTubeWatchViewModel
    let allowsActions: Bool
    /// The signed-in account's name and avatar, for the reply field and the
    /// replies posted from it.
    let replyAuthor: (name: String, avatarURL: URL?)?

    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @State private var showsReplies = false
    /// The comment the reply field answers: this thread's or one of its replies.
    @State private var replyTarget: YouTubeComment?
    @State private var replyDraft = ""

    /// Indent of replies and the reply field under the parent comment's text.
    private static let replyIndent: CGFloat = 38

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            self.rowWithReplyField(for: self.comment)

            if self.comment.repliesContinuation != nil {
                Button {
                    self.showsReplies.toggle()
                    if self.showsReplies {
                        Task {
                            await self.viewModel.loadReplies(for: self.comment)
                        }
                    }
                } label: {
                    Label(
                        self.showsReplies
                            ? String(localized: "Hide replies")
                            : String(localized: "View replies"),
                        systemImage: self.showsReplies ? "chevron.up" : "chevron.down"
                    )
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tint)
                }
                .buttonStyle(.plain)
                .padding(.leading, Self.replyIndent)
            }

            if self.showsReplies {
                if self.viewModel.loadingReplies.contains(self.comment.id) {
                    ProgressView()
                        .controlSize(.small)
                        .padding(.leading, Self.replyIndent)
                } else if let replies = self.viewModel.repliesByComment[self.comment.id] {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(replies) { reply in
                            self.rowWithReplyField(for: reply)
                        }
                    }
                    .padding(.leading, Self.replyIndent)
                }
            } else {
                let confirmed = self.viewModel.confirmedPostedReplies(inThread: self.comment.id)
                if !confirmed.isEmpty {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        ForEach(confirmed) { reply in
                            self.rowWithReplyField(for: reply)
                        }
                    }
                    .padding(.leading, Self.replyIndent)
                }
            }

            // Replies posted from here stay at the end of the thread, shown
            // whether or not the loaded replies are expanded.
            if let posted = self.viewModel.postedReplies[self.comment.id], !posted.isEmpty {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(posted) { reply in
                        self.row(for: reply)
                            .transition(.opacity.combined(with: .move(edge: .top)))
                    }
                }
                .padding(.leading, Self.replyIndent)
            }
        }
        .animation(.easeOut(duration: 0.2), value: self.replyTarget?.id)
        .animation(.easeOut(duration: 0.2), value: self.viewModel.postedReplies[self.comment.id]?.count)
    }

    /// A comment row followed by the reply field while it is the reply target.
    private func rowWithReplyField(for comment: YouTubeComment) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            self.row(for: comment)

            if self.replyTarget?.id == comment.id {
                CommentReplyField(
                    draft: self.$replyDraft,
                    avatarURL: self.replyAuthor?.avatarURL,
                    isPosting: self.isPostingReply,
                    canPost: self.canPostReply,
                    onCancel: self.cancelReply,
                    onPost: self.postReply
                )
                .padding(.leading, Self.replyIndent)
                .transition(.opacity.combined(with: .move(edge: .top)))
            }
        }
    }

    private func row(for comment: YouTubeComment) -> some View {
        CommentRow(
            linkDuration: self.youtubePlayer.timestampLinkDuration(for: self.viewModel.video.videoId),
            comment: comment,
            isLiked: self.viewModel.likedComments.contains(comment.id),
            isDisliked: self.viewModel.dislikedComments.contains(comment.id),
            isReplying: self.replyTarget?.id == comment.id,
            onLike: {
                Task {
                    await self.viewModel.likeComment(comment)
                }
            },
            onDislike: {
                Task {
                    await self.viewModel.dislikeComment(comment)
                }
            },
            onReply: comment.replyParams == nil ? nil : {
                self.startReply(to: comment)
            },
            allowsActions: self.allowsActions,
            allowsReply: !self.isPostingReply
        )
    }

    // MARK: Replying

    private var isPostingReply: Bool {
        self.viewModel.postingReplyThreads.contains(self.comment.id)
    }

    private var canPostReply: Bool {
        CommentReplyDraft.canPost(self.replyDraft, replyingTo: self.replyTarget)
    }

    /// Opens the reply field under `comment`. Pressing Reply on the open
    /// field's comment closes it unless something was typed. Moving the field
    /// to another comment keeps typed text and swaps the mention.
    private func startReply(to comment: YouTubeComment) {
        // The field stays on its comment while its reply posts.
        guard !self.isPostingReply else { return }
        if self.replyTarget?.id == comment.id {
            if CommentReplyDraft.isUntouched(self.replyDraft, replyingTo: self.replyTarget) {
                self.cancelReply()
            }
            return
        }
        self.replyDraft = CommentReplyDraft.moving(self.replyDraft, from: self.replyTarget, to: comment)
        self.replyTarget = comment
    }

    private func cancelReply() {
        self.replyTarget = nil
        self.replyDraft = ""
    }

    private func postReply() {
        guard let target = self.replyTarget, self.canPostReply else { return }
        let draft = self.replyDraft
        Task {
            let posted = await self.viewModel.postReply(
                text: draft,
                to: target,
                inThread: self.comment,
                author: self.replyAuthor
            )
            // Leave the field alone if it moved or changed while posting.
            if posted, self.replyTarget?.id == target.id, self.replyDraft == draft {
                self.cancelReply()
            }
        }
    }
}

// MARK: - CommentReplyField

/// The inline field for replying to a comment: the account's avatar, a
/// growing text field, Cancel, and a send button like the comment composer's.
/// It takes focus when it appears, with the caret at the end. Return posts,
/// Escape cancels.
private struct CommentReplyField: View {
    @Binding var draft: String
    let avatarURL: URL?
    let isPosting: Bool
    let canPost: Bool
    let onCancel: () -> Void
    let onPost: () -> Void

    @FocusState private var isFocused: Bool
    @State private var selection: TextSelection?

    var body: some View {
        HStack(alignment: .bottom, spacing: 8) {
            CachedAsyncImage(
                url: self.avatarURL,
                targetSize: CGSize(width: 24, height: 24)
            ) { image in
                image
                    .resizable()
                    .scaledToFill()
            } placeholder: {
                Circle()
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "person.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(.tertiary)
                    }
            }
            // As big as the avatars of the comments it answers.
            .frame(width: 28, height: 28)
            .clipShape(.circle)
            .padding(.bottom, 3)

            TextField(String(localized: "Add a reply…"), text: self.$draft, selection: self.$selection, axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 12))
                .lineLimit(1 ... 6)
                .focused(self.$isFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .onSubmit(self.onPost)
                .onExitCommand {
                    if !self.isPosting {
                        self.onCancel()
                    }
                }
                .disabled(self.isPosting)
                .accessibilityLabel(String(localized: "Add a reply…"))

            Button(action: self.onCancel) {
                Text("Cancel")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .frame(height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(self.isPosting)

            Button(action: self.onPost) {
                Group {
                    if self.isPosting {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "paperplane.fill")
                            .font(.system(size: 12, weight: .semibold))
                    }
                }
                .frame(width: 30, height: 30)
                .foregroundStyle(self.canPost ? AnyShapeStyle(.white) : AnyShapeStyle(.secondary))
                .compatGlass(
                    interactive: true,
                    tint: self.canPost ? YouTubeWatchView.brandAccent : nil,
                    in: Circle()
                )
                .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(!self.canPost || self.isPosting)
            .accessibilityLabel(String(localized: "Post reply"))
        }
        .task {
            // Let the inserted field join the focus hierarchy before requesting focus.
            await Task.yield()
            guard !Task.isCancelled else { return }
            self.isFocused = true
            // Focusing selects the whole draft; put the caret after a prefilled
            // mention instead, so typing doesn't replace it.
            await Task.yield()
            guard !Task.isCancelled else { return }
            self.selection = TextSelection(insertionPoint: self.draft.endIndex)
        }
    }
}

// MARK: - CommentRow

/// One comment: avatar, author + time, text, and working like/dislike and
/// reply. The author (avatar/name) navigates to their channel.
private struct CommentRow: View {
    /// Timestamps up to this many seconds seek the video; 0 links none.
    let linkDuration: TimeInterval
    let comment: YouTubeComment
    let isLiked: Bool
    let isDisliked: Bool
    /// Whether the reply field is open under this comment.
    let isReplying: Bool
    let onLike: () -> Void
    let onDislike: () -> Void
    /// Opens the reply field; nil when the comment takes no replies.
    let onReply: (() -> Void)?
    let allowsActions: Bool
    /// False while this thread's reply posts, so its target can't move.
    let allowsReply: Bool

    @Environment(YouTubePlayerService.self) private var youtubePlayer

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            self.authorLink {
                self.avatar
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    self.authorLink {
                        Text(self.comment.author)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    if let publishedText = self.comment.publishedText {
                        Text(publishedText)
                            .font(.system(size: 11))
                            .foregroundStyle(.tertiary)
                    }
                }

                Text(YouTubeLinkedText.attributed(self.comment.text, duration: self.linkDuration))
                    .font(.system(size: 12))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .youtubeSeekLinks(self.youtubePlayer)

                HStack(spacing: 14) {
                    Button(action: self.onLike) {
                        HStack(spacing: 4) {
                            Image(systemName: self.isLiked ? "hand.thumbsup.fill" : "hand.thumbsup")
                                .font(.system(size: 11))
                            if let likeCountText = self.comment.likeCountText, !likeCountText.isEmpty {
                                Text(likeCountText)
                                    .font(.system(size: 11))
                            }
                        }
                        .foregroundStyle(self.isLiked ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary))
                    }
                    .buttonStyle(.plain)
                    .disabled(!self.allowsActions || self.comment.likeAction == nil)
                    .accessibilityLabel(String(localized: "Like comment"))

                    Button(action: self.onDislike) {
                        Image(systemName: self.isDisliked ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                            .font(.system(size: 11))
                            .foregroundStyle(self.isDisliked ? AnyShapeStyle(.red) : AnyShapeStyle(.tertiary))
                    }
                    .buttonStyle(.plain)
                    .disabled(!self.allowsActions || self.comment.dislikeAction == nil)
                    .accessibilityLabel(String(localized: "Dislike comment"))

                    if let onReply = self.onReply {
                        Button(action: onReply) {
                            HStack(spacing: 4) {
                                Image(systemName: "arrowshape.turn.up.left")
                                    .font(.system(size: 11))
                                Text("Reply", comment: "Button under a comment that opens a field to reply to it")
                                    .font(.system(size: 11, weight: .semibold))
                            }
                            .foregroundStyle(self.isReplying ? AnyShapeStyle(.tint) : AnyShapeStyle(.tertiary))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!self.allowsActions || !self.allowsReply)
                        .accessibilityLabel(String(localized: "Reply to comment"))
                    }
                }
                .padding(.top, 2)
            }
        }
        .accessibilityElement(children: .contain)
    }

    /// Wraps content in a channel link when the author's channel is known.
    @ViewBuilder
    private func authorLink(@ViewBuilder content: () -> some View) -> some View {
        if let channelId = self.comment.authorChannelId {
            NavigationLink(value: YouTubeRoute.channel(channelId: channelId)) {
                content()
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            content()
        }
    }

    private var avatar: some View {
        CachedAsyncImage(
            url: self.comment.authorAvatarURL,
            targetSize: CGSize(width: 28, height: 28)
        ) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            Circle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                }
        }
        .frame(width: 28, height: 28)
        .clipShape(.circle)
    }
}

// MARK: - YouTubeChaptersSection

/// Watch-page chapters. The carousel hugs the cards, and the header collapses it.
struct YouTubeChaptersSection: View {
    let chapters: [YouTubeChapter]
    /// The chapter playing. It reads the playback position, so only
    /// `ActiveChapterReader` calls it, not the row of cards.
    let activeChapterID: () -> YouTubeChapter.ID?
    let canSeekToChapter: (YouTubeChapter) -> Bool
    let seekToChapter: (YouTubeChapter) -> Void

    @State private var isExpanded: Bool
    @State private var highlightedChapterID: YouTubeChapter.ID?

    init(
        chapters: [YouTubeChapter],
        activeChapterID: @escaping () -> YouTubeChapter.ID?,
        canSeekToChapter: @escaping (YouTubeChapter) -> Bool,
        seekToChapter: @escaping (YouTubeChapter) -> Void,
        initiallyExpanded: Bool = true
    ) {
        self.chapters = chapters
        self.activeChapterID = activeChapterID
        self.canSeekToChapter = canSeekToChapter
        self.seekToChapter = seekToChapter
        self._isExpanded = State(initialValue: initiallyExpanded)
    }

    /// The chapter `time` is in; `chapters` are in order.
    static func activeChapter(in chapters: [YouTubeChapter], at time: TimeInterval) -> YouTubeChapter? {
        guard let chapter = chapters.last(where: { $0.startTime <= time }) else { return nil }
        if let endTime = chapter.endTime, time >= endTime {
            return nil
        }
        return chapter
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                self.isExpanded.toggle()
            } label: {
                HStack(spacing: 6) {
                    Text("Chapters", comment: "Video chapters section header")
                        .font(.title3.bold())

                    Image(systemName: self.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .accessibilityHidden(true)
                }
            }
            .buttonStyle(.plain)
            .accessibilityValue(
                self.isExpanded ? String(localized: "Showing") : String(localized: "Hidden")
            )

            if self.isExpanded {
                CarouselShelf(
                    accessibilityLabel: String(localized: "Video chapters"),
                    pageFraction: 0.82,
                    showsControls: true,
                    controlVerticalAlignment: .center,
                    contentInset: 0
                ) {
                    // Lazy so long chapter lists don't load every thumbnail up
                    // front. A lazy stack sizes its height from the cards it has
                    // built, so `ChapterCard` reserves both title lines to keep
                    // every card, and the hugged row, the same height.
                    LazyHStack(alignment: .top, spacing: 10) {
                        ForEach(self.chapters) { chapter in
                            Button {
                                self.seekToChapter(chapter)
                            } label: {
                                ChapterCard(chapter: chapter, isActive: chapter.id == self.highlightedChapterID)
                            }
                            // The hover fill follows the card's corners.
                            .buttonStyle(.interactiveRow(cornerRadius: ChapterCard.cornerRadius))
                            .accessibilityLabel(
                                String(localized: "Jump to chapter: \(chapter.title)")
                            )
                            .disabled(!self.canSeekToChapter(chapter))
                        }
                    }
                    .padding(.vertical, 2)
                }
                .fixedSize(horizontal: false, vertical: true)
            }
        }
        .background {
            ActiveChapterReader(chapterID: self.activeChapterID, highlightedID: self.$highlightedChapterID)
        }
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.chaptersSection)
    }
}

// MARK: - ActiveChapterReader

/// Follows playback for the chapters: a view of its own, so the cards update
/// when the chapter changes and not with every step of the position.
private struct ActiveChapterReader: View {
    let chapterID: () -> YouTubeChapter.ID?
    @Binding var highlightedID: YouTubeChapter.ID?

    var body: some View {
        Color.clear
            .onChange(of: self.chapterID(), initial: true) { _, id in
                self.highlightedID = id
            }
    }
}

// MARK: - ChapterCard

private struct ChapterCard: View {
    /// A card around its thumbnail; the thumbnail's corners are concentric.
    static let cornerRadius = CornerRadius.large
    static let inset: CGFloat = 8

    let chapter: YouTubeChapter
    let isActive: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            self.thumbnail
                .frame(width: 160, height: 90)
                .clipShape(.rounded(CornerRadius.concentric(Self.cornerRadius, inset: Self.inset)))

            VStack(alignment: .leading, spacing: 3) {
                Text(self.chapter.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)

                Text(self.chapter.timeText ?? Self.formatTime(self.chapter.startTime))
                    .font(.caption)
                    .foregroundStyle(self.isActive ? YouTubeWatchView.brandAccent : .secondary)
            }
        }
        .padding(Self.inset)
        .frame(width: 176, alignment: .leading)
        .background(self.isActive ? YouTubeWatchView.brandAccent.opacity(0.14) : Color.secondary.opacity(0.08), in: .rounded(Self.cornerRadius))
        .contentShape(.rounded(Self.cornerRadius))
    }

    private var thumbnail: some View {
        CachedAsyncImage(
            url: self.chapter.thumbnailURL,
            targetSize: CGSize(width: 192, height: 108)
        ) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            Rectangle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "text.append")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.secondary)
                }
        }
    }

    private static func formatTime(_ seconds: TimeInterval) -> String {
        let totalSeconds = max(0, Int(seconds.rounded(.down)))
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, minutes, seconds)
        }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

// MARK: - RelatedVideoRow

/// Compact related-rail row sized for the right column: a smaller thumbnail than Search's
/// rows, with their text (`VideoRowView`).
private struct RelatedVideoRow: View {
    let video: YouTubeVideo

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VideoThumbnailView(video: self.video)
                .frame(width: 140)

            VStack(alignment: .leading, spacing: 3) {
                Text(self.video.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)

                if let channelName = self.video.channelName {
                    Text(channelName)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let viewCountText = self.video.viewCountText {
                    Text(viewCountText)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let watchSurface = "youtubeContent.watchSurface"
    static let chaptersSection = "youtubeContent.chaptersSection"
    static let commentsSection = "youtubeContent.commentsSection"
    static let commentField = "youtubeContent.commentField"
    static let commentPostButton = "youtubeContent.commentPostButton"
    static let subscribeButton = "youtubeContent.subscribeButton"
    static let watchMoveHere = "youtubeContent.watchMoveHere"
}

// MARK: - Full View

private extension YouTubeWatchView {
    static let videoScrollID = "watch-video"

    /// Whether this page shows its video in full view (ADR-0066).
    var isFullView: Bool {
        self.fullView.isActive && self.presentsLiveSurface
    }

    /// Offers full view for this page's window while the page shows the
    /// playing video, and takes it back when the page stops showing it.
    func updateFullViewRegistration() {
        if let window = self.hostWindow, self.presentsLiveSurface {
            self.fullView.register(window: window, player: self.youtubePlayer, page: self.fullViewPage)
        } else {
            self.fullView.unregister(page: self.fullViewPage)
        }
    }

    /// The player's page has not shown this video's media yet.
    private var coversLoadingPage: Bool {
        self.youtubePlayer.isPlaybackLoading
            && !self.youtubePlayer.isDurationKnown
            && !self.youtubePlayer.isShowingAd
    }

    /// The playing video, 16:9.
    var liveSurface: some View {
        YouTubeWatchSurfaceView()
            .accessibilityIdentifier(AccessibilityID.YouTubeContent.watchSurface)
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                // The page is white until YouTube's own has drawn: about two
                // seconds of white across the window when a video opens. Black
                // stands over it until the player first reports its media.
                // Never over an advertisement, and the player's own wait ends
                // (`playbackLoadingTimeout`) if the page never gets there, so
                // a message from YouTube in its place is not hidden for good.
                if self.coversLoadingPage {
                    Color.black
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                        .transition(.opacity)
                }
            }
            .animation(.easeOut(duration: 0.2), value: self.coversLoadingPage)
            .overlay {
                YouTubeAutoplayCountdownOverlay()
            }
            .animation(.easeInOut(duration: 0.25), value: self.youtubePlayer.autoplayPendingVideo == nil)
    }
}

// MARK: - FullViewHost

/// What decides whether this page offers full view: its window, and whether
/// it shows the playing video.
private struct FullViewHost: Equatable {
    let window: NSWindow?
    let presentsLiveSurface: Bool

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.window === rhs.window && lhs.presentsLiveSurface == rhs.presentsLiveSurface
    }
}

// MARK: - YouTubeWatchVideoBand

/// The band the watch page's video sits in: as wide as the page and 16:9
/// tall, in any window, so the video has no black beside it. In a wide,
/// short window it runs past the window's bottom and the title is a scroll
/// away. What it holds is laid out across the whole band.
struct YouTubeWatchVideoBand: Layout {
    static func height(width: CGFloat) -> CGFloat {
        width * 9 / 16
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews _: Subviews, cache _: inout ()) -> CGSize {
        let width = proposal.replacingUnspecifiedDimensions().width
        return CGSize(width: width, height: Self.height(width: width))
    }

    func placeSubviews(in bounds: CGRect, proposal _: ProposedViewSize, subviews: Subviews, cache _: inout ()) {
        for subview in subviews {
            subview.place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        }
    }
}
