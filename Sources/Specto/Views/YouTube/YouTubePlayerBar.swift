import SwiftUI

#if os(macOS)
    private typealias YouTubePlayerBarGlassContainer = CompatGlassContainer
#else
    private typealias YouTubePlayerBarGlassContainer = IPadPlayerBarGlassContainer
#endif

// MARK: - YouTubePlayerBar

/// The Liquid Glass player bar for inline and detached YouTube playback.
struct YouTubePlayerBar: View {
    private static var brandAccent: Color {
        PackageResourceLookup.brandAccent
    }

    @Environment(AuthService.self) private var authService
    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @Environment(YouTubeViewModelStore.self) private var youtubeStore: YouTubeViewModelStore?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private let isDetachedWindow: Bool
    private let onVolumeOverlayChange: (Bool) -> Void

    /// Namespace for glass effect morphing.
    @Namespace private var playerNamespace

    @State private var settings = SettingsManager.shared
    @State private var volumeValue: Double = 1.0
    @State private var isAdjustingVolume = false
    @State private var showsVolumeOverlay = false
    @State private var chapterPreviewMarker: PlayerBarProgressMarker?
    @State private var airPlayAnchor = AirPlayPickerAnchor()
    @State private var widthClass = PlayerBarWidthClass()

    init(isDetachedWindow: Bool, onVolumeOverlayChange: @escaping (Bool) -> Void = { _ in }) {
        self.isDetachedWindow = isDetachedWindow
        self.onVolumeOverlayChange = onVolumeOverlayChange
    }

    var body: some View {
        YouTubePlayerBarGlassContainer(spacing: 0) {
            // The bar's width only matters where it crosses a breakpoint, so
            // the body reads which side of each it's on, not the width: a
            // sidebar animation or a window resize changes the width on every
            // frame, and the bar's buttons don't need building again for it.
            let usesCompactDetails = self.widthClass.usesCompactDetails
            let showsSurfaceSlot = self.showsSurfaceSlot
            let fullLeading = self.shownItems(in: .leading, compact: usesCompactDetails)
            let leading = self.widthClass.hidesDetails ? YouTubePlayerBarMetrics.narrowLeading(fullLeading) : fullLeading
            let trailing = self.shownItems(in: .trailing, compact: usesCompactDetails)
            let hiddenDetailsBreakpoint = self.hiddenDetailsBreakpoint(hasSurfaceSlot: showsSurfaceSlot)

            HStack(spacing: 10) {
                if showsSurfaceSlot || !leading.isEmpty {
                    self.leadingSide(leading, showsSurfaceSlot: showsSurfaceSlot, compact: usesCompactDetails)
                        .frame(
                            width: YouTubePlayerBarMetrics.sideWidth(
                                leading,
                                area: .leading,
                                compact: usesCompactDetails,
                                hasSurfaceSlot: showsSurfaceSlot
                            ),
                            height: 52
                        )
                }

                self.youtubeProgressSection
                    .padding(.leading, leading.isEmpty && !showsSurfaceSlot ? PlayerBarItemSpacing.emptySideInset : 0)
                    .padding(.trailing, trailing.isEmpty ? PlayerBarItemSpacing.emptySideInset : 0)
                    .frame(maxWidth: .infinity)
                    .frame(height: 52)

                if !trailing.isEmpty {
                    self.sideRow(trailing, area: .trailing, compact: usesCompactDetails)
                        .frame(
                            width: YouTubePlayerBarMetrics.sideWidth(trailing, area: .trailing, compact: usesCompactDetails),
                            height: 52
                        )
                }
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .frame(height: 52)
            .onGeometryChange(for: PlayerBarWidthClass.self) { [hiddenDetailsBreakpoint] proxy in
                PlayerBarWidthClass(
                    usesCompactDetails: proxy.size.width <= PlayerBarLayout.compactDetailsBreakpoint,
                    hidesDetails: proxy.size.width <= hiddenDetailsBreakpoint
                )
            } action: { widthClass in
                self.widthClass = widthClass
            }
            #if os(macOS)
            .contextMenu {
                Button(String(localized: "Customize Player Bar…")) {
                    PlayerBarCustomization.shared.present(for: .video)
                }
            }
            .compatGlass(interactive: true, in: .capsule)
            .compatGlassID("youtubePlayerBar", in: self.playerNamespace)
            .tourAnchor(.playerBar, arrowEdge: .top, isEnabled: !self.isDetachedWindow)
            #else
            // iPadOS grows a menu out of the glass its button sits in, so with the
            // bar's items inside the capsule's glass the gear's menu took the whole
            // bar away while it was open. The glass sits behind the items instead,
            // as the Mac's queue panel does, and each menu opens from its button.
            // A glass container would draw that glass over the items, so on iPad
            // the bar has none (`YouTubePlayerBarGlassContainer`).
            .background {
                Color.clear.compatGlass(in: .capsule)
            }
            // As on the Mac, the bar's own menu opens Customize, so taking the gear
            // off the bar never loses the way back to it.
            .contextMenu {
                Button(String(localized: "Customize Player Bar…")) {
                    PlayerBarCustomization.shared.present(for: .video)
                }
            }
            #endif
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
        .background(alignment: .bottom) {
            self.playerAreaFade
        }
        .onChange(of: self.currentSeekIdentity) { _, _ in
            self.chapterPreviewMarker = nil
        }
        .onChange(of: self.canSeek) { _, _ in
            self.chapterPreviewMarker = nil
        }
        .onChange(of: self.youtubePlayer.volume) { _, newValue in
            if !self.isAdjustingVolume {
                self.volumeValue = newValue
            }
        }
        .onChange(of: self.showsVolumeOverlay) { _, isPresented in self.onVolumeOverlayChange(isPresented) }
        .onAppear {
            self.volumeValue = self.youtubePlayer.volume
        }
    }

    private var playerAreaFade: some View {
        LinearGradient(
            colors: [
                Self.windowBackground.opacity(0),
                Self.windowBackground.opacity(0.22),
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .frame(height: 44)
        .frame(maxWidth: .infinity)
        .padding(.bottom, -8)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: - Updated Player Layout

    // MARK: - Items

    /// Only the resizable detached window gets this narrow; below it the
    /// leading side's details would collide with the transport controls.
    private func hiddenDetailsBreakpoint(hasSurfaceSlot: Bool) -> CGFloat {
        YouTubePlayerBarMetrics.hiddenDetailsBreakpoint(
            leading: self.shownItems(in: .leading, compact: true),
            trailing: self.shownItems(in: .trailing, compact: true),
            center: self.shownItems(in: .center, compact: true),
            hasSurfaceSlot: hasSurfaceSlot
        )
    }

    /// Whether the bar starts with the fixed video slot (ADR-0073).
    private var showsSurfaceSlot: Bool {
        YouTubePlayerBarSurfaceSlot.isShown(
            isDetachedWindow: self.isDetachedWindow,
            hasCurrentVideo: self.youtubePlayer.currentVideo != nil,
            surfaceLocation: self.youtubePlayer.surfaceLocation,
            leaveBehavior: Self.leaveBehavior(settings: self.settings),
            isInSystemPictureInPicture: self.youtubePlayer.isInSystemPictureInPicture
        )
    }

    /// Which items the bar shows, and where (customizable).
    private var layout: PlayerBarConfiguration<YouTubePlayerBarItem> {
        self.settings.youtubePlayerBar
    }

    /// The area's items that draw something right now.
    private func shownItems(in area: PlayerBarArea, compact: Bool) -> [YouTubePlayerBarItem] {
        self.layout.items(in: area).filter { self.isShown($0, compact: compact) }
    }

    private func isShown(_ item: YouTubePlayerBarItem, compact: Bool) -> Bool {
        #if os(iOS)
            guard !Self.leftOutOnIPad.contains(item) else { return false }
        #endif
        return switch item {
        case .thumbnail:
            // The video slot shows the thumbnail while it's there.
            !self.showsSurfaceSlot
        case .videoInfo:
            !compact
        // The Guest keeps these on this Mac (ADR-0069).
        case .like, .dislike, .watchLater, .saveToPlaylist:
            self.authService.hasLibrary
        case .subscribe, .subscribeIcon:
            self.authService.hasLibrary && self.currentChannelId != nil
        case .skipBack, .skipForward, .skipBack5, .skipForward5, .skipBack10, .skipForward10,
             .skipBack15, .skipForward15, .skipBack60, .skipForward60:
            !self.isUnseekableLive
        #if os(macOS)
            case .floatOnTop:
                self.showsFloatOnTopControl
        #endif
        case .closeVideo:
            YouTubePlayerBarItem.showsCloseVideo(surfaceLocation: self.youtubePlayer.surfaceLocation)
        case .settingsMenu:
            // Always has Customize Player Bar…, even with no picker to show.
            true
        case .captions, .quality, .playbackSpeed, .audioTrack:
            YouTubePlayerBarMenu.isShown(item, player: self.youtubePlayer)
        default:
            true
        }
    }

    /// The leading side: the video slot at the capsule's end when it shows,
    /// then the side's items.
    @ViewBuilder
    private func leadingSide(_ items: [YouTubePlayerBarItem], showsSurfaceSlot: Bool, compact: Bool) -> some View {
        if showsSurfaceSlot {
            HStack(spacing: PlayerBarItemSpacing.nextToBlock) {
                YouTubePlayerBarSurfaceSlot()
                if !items.isEmpty {
                    PlayerBarItemRow(items: items, isBlock: YouTubePlayerBarMetrics.isBlock) { item in
                        self.itemView(item, compact: compact)
                    }
                }
            }
            .padding(.leading, YouTubePlayerBarMetrics.surfaceSlotInset)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        } else {
            self.sideRow(items, area: .leading, compact: compact)
        }
    }

    /// One side of the bar, inset from the capsule's end.
    private func sideRow(_ items: [YouTubePlayerBarItem], area: PlayerBarArea, compact: Bool) -> some View {
        let isLeading = area == .leading
        return PlayerBarItemRow(items: items, isBlock: YouTubePlayerBarMetrics.isBlock) { item in
            self.itemView(item, compact: compact)
        }
        .padding(
            isLeading ? .leading : .trailing,
            isLeading ? YouTubePlayerBarMetrics.leadingInset : YouTubePlayerBarMetrics.trailingInset
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isLeading ? .leading : .trailing)
    }

    @ViewBuilder
    private func itemView(_ item: YouTubePlayerBarItem, compact: Bool) -> some View { // swiftlint:disable:this cyclomatic_complexity
        switch item {
        case .thumbnail:
            self.thumbnailView
        case .channelAvatar:
            self.channelAvatar
        case .videoInfo:
            self.detailsBlock(for: .videoInfo)
        case .channelInfo:
            HStack(spacing: YouTubePlayerBarMetrics.avatarTitleSpacing) {
                self.channelAvatar
                if !compact {
                    self.detailsBlock(for: .channelInfo)
                }
            }
        case .subscribe, .subscribeIcon:
            if let channelId = self.currentChannelId {
                YouTubePlayerBarSubscribeButton(
                    channelId: channelId,
                    client: self.youtubePlayer.youtubeClient,
                    isCompact: item == .subscribeIcon
                )
            }
        case .like:
            self.likeButton
        case .dislike:
            self.dislikeButton
        case .skipBack, .skipForward, .skipBack5, .skipForward5, .skipBack10, .skipForward10,
             .skipBack15, .skipForward15, .skipBack60, .skipForward60:
            if let seek = item.seek {
                YouTubePlayerBarSeekButton(seconds: seek.seconds, isForward: seek.isForward, canSeek: self.canSeek)
            }
        case .previousVideo, .nextVideo:
            YouTubePlayerBarVideoSkipButton(isForward: item == .nextVideo)
        case .playPause:
            self.playPauseButton
        case .share:
            YouTubePlayerBarShareButton()
        #if os(macOS)
            case .volume:
                self.volumeButton
            case .volumeSlider:
                self.volumeSliderItem
        #endif
        case .fullView:
            self.fullViewButton
        case .watchLater:
            self.watchLaterButton
        case .saveToPlaylist:
            YouTubePlayerBarPlaylistMenu()
        case .airPlay:
            #if os(macOS)
                self.airPlayButton
            #else
                IPadPlayerBarAirPlayButton()
            #endif
        case .captions, .quality, .playbackSpeed, .audioTrack:
            YouTubePlayerBarMenu(item: item)
        case .settingsMenu:
            YouTubeVideoSettingsMenu(items: self.layout.items(in: .settingsMenu))
        #if os(macOS)
            case .floatOnTop:
                self.youtubeFloatOnTopButton
        #endif
        case .pictureInPicture:
            #if os(macOS)
                self.pictureInPictureButton
            #else
                IPadPlayerBarPictureInPictureButton()
            #endif
        case .closeVideo:
            self.closeVideoButton
        case .queue:
            YouTubePlayerBarQueueButton()
        case .sleepTimer:
            SleepTimerBarButton()
        #if os(iOS)
            case .volume, .volumeSlider, .floatOnTop:
                // Left out on the iPad (`YouTubePlayerBar.leftOutOnIPad`).
                EmptyView()
        #endif
        case .space, .flexibleSpace:
            PlayerBarSpace(isFlexible: item == .flexibleSpace)
        }
    }

    private var channelAvatar: some View {
        YouTubePlayerBarChannelAvatar(
            url: self.youtubePlayer.currentChannel?.thumbnailURL,
            canOpenChannel: self.canNavigateToCurrentChannel,
            onOpenChannel: self.openCurrentChannel
        )
    }

    /// A details block with the lines the user picked for `item`. While a
    /// chapter preview shows, the first line names the chapter and the second
    /// stays empty, as the title block always did.
    private func detailsBlock(for item: YouTubePlayerBarItem) -> some View {
        let lines = self.settings.youtubePlayerBarDetails.lines(for: item) ?? .standard
        if self.isShowingChapterPreview {
            return YouTubePlayerBarDetailsBlock(
                first: .text(self.videoDetailsTitle, identity: self.currentTitleIdentity),
                second: nil
            )
        }
        return YouTubePlayerBarDetailsBlock(
            first: self.detailLine(lines.first),
            second: lines.second.map { self.detailLine($0) }
        )
    }

    private func detailLine(_ field: YouTubePlayerBarDetailField) -> YouTubePlayerBarDetailsBlock.Line {
        switch field {
        case .title:
            return .text(self.videoDetailsTitle, identity: self.currentTitleIdentity)
        case .channel:
            let name = self.youtubePlayer.currentVideo?.channelName
                ?? self.youtubePlayer.currentChannel?.name
                ?? String(localized: "YouTube")
            return .link(name, isEnabled: self.canNavigateToCurrentChannel, action: self.openCurrentChannel)
        case .views:
            return .text(self.youtubePlayer.currentViewCountText ?? "", identity: "views")
        case .date:
            return .text(self.youtubePlayer.currentPublishedText ?? "", identity: "date")
        case .viewsAndDate:
            let text = [self.youtubePlayer.currentViewCountText, self.youtubePlayer.currentPublishedText]
                .compactMap(\.self)
                .joined(separator: " · ")
            return .text(text, identity: "viewsAndDate")
        case .subscribers:
            // Opens the channel too: the count belongs to it.
            let text = self.youtubePlayer.currentChannel?.subscriberCountText ?? ""
            var action: (() -> Void)?
            if self.canNavigateToCurrentChannel {
                action = { self.openCurrentChannel() }
            }
            return .text(text, identity: "subscribers", action: action)
        }
    }

    private var thumbnailView: some View {
        PlayerBarArtworkView(
            width: 57,
            height: 32,
            cornerRadius: 6,
            glowSources: self.currentVideoGlowSources,
            glowIdentity: self.currentVideoGlowIdentity,
            glowTargetSize: CGSize(width: 64, height: 36),
            showsHoverOverlay: false
        ) {
            CachedAsyncImage(
                url: self.youtubePlayer.currentVideo?.thumbnailURL,
                targetSize: CGSize(width: 64, height: 36)
            ) { image in
                image
                    .resizable()
                    .scaledToFill()
            } placeholder: {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: "play.rectangle")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
            }
            .frame(width: 57, height: 32)
            .clipShape(.rect(cornerRadius: 6, style: .continuous))
        }
        .accessibilityHidden(self.youtubePlayer.currentVideo == nil)
    }

    private var likeButton: some View {
        PlayerBarIconButton(
            action: {
                Task {
                    await self.youtubePlayer.toggleLike()
                }
            },
            isSelected: self.youtubePlayer.currentRating == .like,
            accessibilityID: AccessibilityID.YouTubeContent.watchLikeButton,
            accessibilityLabel: String(localized: "Like"),
            icon: {
                Image(systemName: self.youtubePlayer.currentRating == .like ? "hand.thumbsup.fill" : "hand.thumbsup")
                    .font(.system(size: 16, weight: .regular))
                    .frame(width: 10, height: 16)
                    .foregroundStyle(self.youtubePlayer.currentRating == .like ? Self.brandAccent : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        )
        .symbolEffect(.bounce, value: self.youtubePlayer.currentRating == .like)
        .disabled(self.youtubePlayer.currentVideo == nil)
    }

    private var dislikeButton: some View {
        PlayerBarIconButton(
            action: {
                Task {
                    await self.youtubePlayer.toggleDislike()
                }
            },
            isSelected: self.youtubePlayer.currentRating == .dislike,
            accessibilityID: AccessibilityID.YouTubeContent.watchDislikeButton,
            accessibilityLabel: String(localized: "Dislike"),
            icon: {
                Image(systemName: self.youtubePlayer.currentRating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                    .font(.system(size: 16, weight: .regular))
                    .frame(width: 10, height: 16)
                    .foregroundStyle(self.youtubePlayer.currentRating == .dislike ? Self.brandAccent : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        )
        .symbolEffect(.bounce, value: self.youtubePlayer.currentRating == .dislike)
        .disabled(self.youtubePlayer.currentVideo == nil)
    }

    private var currentVideoGlowSources: [URL] {
        guard let video = self.youtubePlayer.currentVideo else { return [] }
        return self.uniqueURLs([
            self.fallbackThumbnailURL(for: video.videoId),
            video.thumbnailURL,
        ])
    }

    private var currentVideoGlowIdentity: String? {
        guard let video = self.youtubePlayer.currentVideo else { return nil }
        return video.videoId
    }

    private func fallbackThumbnailURL(for videoId: String) -> URL? {
        URL(string: "https://i.ytimg.com/vi/\(videoId)/mqdefault.jpg")
    }

    private var currentTitleIdentity: String {
        [
            self.youtubePlayer.currentVideo?.id ?? "none",
            self.youtubePlayer.currentVideo?.title ?? "none",
            self.chapterPreviewMarker?.id ?? "none",
        ].joined(separator: "|")
    }

    private var videoDetailsTitle: String {
        guard let chapterPreviewMarker, let title = chapterPreviewMarker.title else {
            return self.youtubePlayer.currentVideo?.title ?? String(localized: "Not Playing")
        }
        if let subtitle = chapterPreviewMarker.subtitle {
            return "\(subtitle) · \(title)"
        }
        return title
    }

    private var isShowingChapterPreview: Bool {
        self.chapterPreviewMarker?.title != nil
    }

    private var youtubeProgressSection: some View {
        ZStack(alignment: .top) {
            Group {
                if self.youtubePlayer.isShowingAd {
                    PlayerBarAdIndicator()
                } else {
                    YouTubePlayerBarTimelineLane(
                        accent: Self.brandAccent,
                        markers: self.chapterProgressMarkers,
                        segments: self.chapterProgressSegments,
                        isLive: self.isUnseekableLive,
                        canSeek: self.canSeek,
                        onMarkerPreviewChange: { self.chapterPreviewMarker = $0 }
                    )
                }
            }
            .padding(.top, 18)
            // Match the music player's segmented lane layering so chapter tooltips stay above
            // transport controls without intercepting their clicks.
            .zIndex(1)

            self.youtubeTransportControls
                .padding(.top, 2)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// The buttons above the timeline, from the layout's center items.
    private var youtubeTransportControls: some View {
        PlayerBarItemRow(items: self.shownItems(in: .center, compact: false), isBlock: YouTubePlayerBarMetrics.isBlock) { item in
            self.itemView(item, compact: false)
        }
    }

    private var playPauseButton: some View {
        PlayerBarIconButton(
            action: {
                self.youtubePlayer.playPause()
            },
            accessibilityID: AccessibilityID.YouTubeContent.watchPlayPause,
            accessibilityLabel: self.youtubePlayer.isPlaying ? String(localized: "Pause") : String(localized: "Play"),
            icon: {
                Image(systemName: self.youtubePlayer.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 20, weight: .regular))
                    .frame(width: 12, height: 20)
                    .foregroundStyle(.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        )
        .compatGlassID("youtubePlayPause", in: self.playerNamespace)
        .disabled(self.youtubePlayer.currentVideo == nil)
    }

    #if os(macOS)
        private var volumeButton: some View {
            PlayerBarIconButton(
                action: self.toggleYouTubeVolumeOverlay,
                accessibilityLabel: String(localized: "Volume"),
                accessibilityValue: "\(Int(self.displayedVolume * 100))%",
                icon: {
                    Image(systemName: self.volumeIcon)
                        .font(.system(size: 15, weight: .regular))
                        .frame(width: 10, height: 15)
                        .foregroundStyle(.primary)
                        .contentTransition(.symbolEffect(.replace))
                }
            )
            .playerBarVolumeOverlay(isPresented: self.$showsVolumeOverlay) {
                self.youtubeVolumeOverlay
            }
        }
    #endif

    private var fullViewButton: some View {
        PlayerBarIconButton(
            action: self.openYouTubeFullView,
            accessibilityID: AccessibilityID.YouTubeContent.watchFullView,
            accessibilityLabel: String(localized: "Full view"),
            icon: {
                Image(systemName: Self.isInFullView
                    ? "arrow.down.right.and.arrow.up.left"
                    : "arrow.up.left.and.arrow.down.right")
                    .font(.system(size: 15, weight: .regular))
                    .frame(width: 16, height: 16)
                    .foregroundStyle(.primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        )
        .disabled(self.youtubePlayer.currentVideo == nil)
    }

    private var watchLaterButton: some View {
        PlayerBarIconButton(
            action: {
                Task {
                    await self.youtubePlayer.toggleWatchLater()
                }
            },
            isSelected: self.youtubePlayer.isInWatchLater,
            accessibilityID: AccessibilityID.YouTubeContent.watchLaterButton,
            accessibilityLabel: String(localized: "Add to Watch Later"),
            icon: {
                Image(systemName: self.youtubePlayer.isInWatchLater ? "clock.fill" : "clock")
                    .font(.system(size: 15, weight: .regular))
                    .frame(width: 16, height: 16)
                    .foregroundStyle(self.youtubePlayer.isInWatchLater ? Self.brandAccent : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
        )
        .symbolEffect(.bounce, value: self.youtubePlayer.isInWatchLater)
        .disabled(self.youtubePlayer.currentVideo == nil)
    }

    private var airPlayButton: some View {
        PlayerBarIconButton(
            action: {
                self.youtubePlayer.showAirPlayPicker(at: self.airPlayAnchor.screenPoint)
            },
            accessibilityLabel: String(localized: "AirPlay"),
            icon: {
                Image(systemName: "airplayvideo")
                    .font(.system(size: 16, weight: .regular))
                    .frame(width: 10, height: 16)
                    .foregroundStyle(.primary)
            }
        )
        .background {
            AirPlayPickerAnchorView(anchor: self.airPlayAnchor)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .disabled(self.youtubePlayer.currentVideo == nil)
    }

    private var pictureInPictureButton: some View {
        PlayerBarIconButton(
            action: self.toggleYouTubePictureInPicture,
            isSelected: self.youtubePlayer.surfaceLocation == .floating,
            accessibilityID: AccessibilityID.YouTubeContent.watchPictureInPicture,
            accessibilityLabel: self.youtubePlayer.surfaceLocation == .floating
                ? String(localized: "Pop video back into Specto")
                : YouTubePlayerBarItem.pictureInPicture.title
        ) {
            Image(systemName: self.youtubePlayer.surfaceLocation == .floating ? "pip.exit" : "pip.enter")
                .font(.system(size: 15, weight: .regular))
                .frame(width: 13, height: 14)
                .foregroundStyle(self.youtubePlayer.surfaceLocation == .floating ? Self.brandAccent : .primary)
                .contentTransition(.symbolEffect(.replace))
        }
        .disabled(self.youtubePlayer.currentVideo == nil || self.youtubePlayer.isWindowFullscreen)
    }

    private var closeVideoButton: some View {
        PlayerBarIconButton(
            action: { self.youtubePlayer.stop() },
            accessibilityID: AccessibilityID.YouTubeContent.playerBarCloseVideo,
            accessibilityLabel: String(localized: "Close Video"),
            icon: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .regular))
                    .frame(width: 16, height: 16)
                    .foregroundStyle(.primary)
            }
        )
        .disabled(self.youtubePlayer.currentVideo == nil)
    }

    #if os(macOS)
        private var youtubeVolumeOverlay: some View {
            PlayerBarVolumePopover(
                value: self.$volumeValue,
                accent: Self.brandAccent,
                accessibilityIdentifier: AccessibilityID.YouTubeContent.watchVolumeSlider,
                onEditingChanged: self.volumeEditingChanged,
                onValueChanged: self.volumeValueChanged
            )
        }

        /// The Volume Slider item: the same slider, flat on the bar.
        private var volumeSliderItem: some View {
            PlayerBarVolumeSlider(
                value: self.$volumeValue,
                axis: .horizontal,
                accent: Self.brandAccent,
                accessibilityIdentifier: AccessibilityID.YouTubeContent.watchVolumeSliderItem,
                onEditingChanged: self.volumeEditingChanged,
                onValueChanged: self.volumeValueChanged
            )
        }
    #endif

    private func volumeEditingChanged(_ editing: Bool) {
        self.isAdjustingVolume = editing
        if !editing {
            self.youtubePlayer.volume = self.volumeValue
        }
    }

    private func volumeValueChanged(_ newValue: Double) {
        if self.isAdjustingVolume {
            self.youtubePlayer.volume = newValue
        }
    }

    private var currentSeekIdentity: String {
        self.youtubePlayer.currentVideo?.videoId ?? "none"
    }

    private var chapterProgressMarkers: [PlayerBarProgressMarker] {
        guard self.canSeek else { return [] }
        return self.youtubePlayer.chapters.compactMap { chapter in
            guard chapter.startTime > 0, chapter.startTime < self.youtubePlayer.duration else { return nil }
            return PlayerBarProgressMarker(
                id: chapter.id,
                fraction: chapter.startTime / self.youtubePlayer.duration,
                title: chapter.title,
                subtitle: chapter.timeText ?? Self.formatTime(chapter.startTime)
            )
        }
    }

    private var chapterProgressSegments: [PlayerBarProgressSegment] {
        guard self.canSeek else { return [] }
        return Self.chapterProgressSegments(
            chapters: self.youtubePlayer.chapters,
            duration: self.youtubePlayer.duration
        )
    }

    private var isLive: Bool {
        self.youtubePlayer.currentVideo?.isLive == true
    }

    /// A live stream seeks only when the streamer allows rewinding (DVR); the
    /// page then reports its seekable window as the duration.
    private var canSeek: Bool {
        self.youtubePlayer.duration > 0 && !self.youtubePlayer.isShowingAd
            && (!self.isLive || self.youtubePlayer.isLiveSeekable)
    }

    /// A live stream without DVR: nothing to scrub or skip, and the lane
    /// shows LIVE instead of times.
    private var isUnseekableLive: Bool {
        self.isLive && !self.youtubePlayer.isLiveSeekable
    }

    private var canNavigateToCurrentChannel: Bool {
        self.navigationStore != nil && self.currentChannelId != nil
    }

    /// Pushed pages and the detached window sit outside the store's
    /// environment, so fall back to the store of the pages on screen, which
    /// the content view hands the page refresher.
    private var navigationStore: YouTubeViewModelStore? {
        self.youtubeStore ?? YouTubePageRefresh.shared.store
    }

    /// The video's channel, or the channel the watch page loaded for it when
    /// the card it was opened from carried none.
    private var currentChannelId: String? {
        if let channelId = self.youtubePlayer.currentVideo?.channelId, !channelId.isEmpty {
            return channelId
        }
        guard let channelId = self.youtubePlayer.currentChannel?.channelId, !channelId.isEmpty else {
            return nil
        }
        return channelId
    }

    private func openCurrentChannel() {
        guard let channelId = self.currentChannelId else { return }
        self.navigationStore?.navigationPath.append(YouTubeRoute.channel(channelId: channelId))
    }

    #if os(macOS)
        private var volumeIcon: String {
            PlayerBarVolumeSlider.symbol(for: self.displayedVolume)
        }
    #endif

    private var displayedVolume: Double {
        self.isAdjustingVolume ? self.volumeValue : self.youtubePlayer.volume
    }

    private func toggleYouTubeVolumeOverlay() {
        let isPresented = !self.showsVolumeOverlay
        withAnimation(AppAnimation.quick) {
            self.showsVolumeOverlay = isPresented
        }
    }

    private func openYouTubeFullView() {
        self.youtubePlayer.openFullView()
    }

    private func toggleYouTubePictureInPicture() {
        guard !self.youtubePlayer.isWindowFullscreen else { return }
        self.youtubePlayer.togglePictureInPicture()
    }
}

extension YouTubePlayerBar {
    #if os(macOS)
        static func shouldShowFloatOnTopControl(
            isDetachedWindow: Bool,
            surfaceLocation: YouTubePlayerService.SurfaceLocation,
            isFullscreenOrTransitioning: Bool
        ) -> Bool {
            isDetachedWindow && YouTubeVideoWindowLevelPolicy.canToggleFloatOnTop(
                isFloating: surfaceLocation == .floating,
                isFullscreenOrTransitioning: isFullscreenOrTransitioning
            )
        }
    #endif
}

private extension YouTubePlayerBar {
    func uniqueURLs(_ urls: [URL?]) -> [URL] {
        var seen = Set<URL>()
        return urls.compactMap { url in
            guard let url, seen.insert(url).inserted else { return nil }
            return url
        }
    }

    #if os(macOS)
        var youtubeFloatOnTopButton: some View {
            let help = String(localized: "Keep the video above standard windows on this Space.")

            return PlayerBarIconButton(
                action: self.toggleYouTubeFloatOnTop,
                isSelected: self.settings.keepYouTubeVideoOnTop,
                accessibilityID: AccessibilityID.YouTubeContent.videoWindowFloatOnTop,
                accessibilityLabel: String(localized: "Float on Top"),
                accessibilityValue: self.settings.keepYouTubeVideoOnTop
                    ? String(localized: "On")
                    : String(localized: "Off")
            ) {
                Image(systemName: self.settings.keepYouTubeVideoOnTop ? "pin.fill" : "pin")
                    .font(.system(size: 15, weight: .regular))
                    .frame(width: 14, height: 16)
                    .foregroundStyle(self.settings.keepYouTubeVideoOnTop ? Self.brandAccent : .primary)
                    .contentTransition(.symbolEffect(.replace))
            }
            .accessibilityHint(Text(help))
            .help(help)
        }

        var showsFloatOnTopControl: Bool {
            Self.shouldShowFloatOnTopControl(
                isDetachedWindow: self.isDetachedWindow,
                surfaceLocation: self.youtubePlayer.surfaceLocation,
                isFullscreenOrTransitioning: self.youtubePlayer.isWindowFullscreen
            )
        }

        func toggleYouTubeFloatOnTop() {
            self.settings.keepYouTubeVideoOnTop.toggle()
        }
    #endif
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let watchPlayPause = "youtubeContent.watchPlayPause"
    static let watchLikeButton = "youtubeContent.watchLikeButton"
    static let watchDislikeButton = "youtubeContent.watchDislikeButton"
    static let watchLaterButton = "youtubeContent.watchLaterButton"
    static let watchPictureInPicture = "youtubeContent.watchPictureInPicture"
    static let watchFullView = "youtubeContent.watchFullView"
    static let watchVolumeSlider = "youtubeContent.watchVolumeSlider"
    static let watchVolumeSliderItem = "youtubeContent.watchVolumeSliderItem"
    static let captionsButton = "youtubeContent.captionsButton"
    static let qualityButton = "youtubeContent.qualityButton"
    static let qualityMenuButton = "youtubeContent.qualityMenuButton"
    static let playbackSpeedButton = "youtubeContent.playbackSpeedButton"
    static let audioTrackButton = "youtubeContent.audioTrackButton"
    static let audioTrackMenu = "youtubeContent.audioTrackMenu"
    static let playbackSpeedMenu = "youtubeContent.playbackSpeedMenu"
}
