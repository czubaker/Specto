import SwiftUI

// MARK: - YouTubeHomeView

/// YouTube's Home: Continue Watching, YouTube's categories, and the recommended
/// feed as an adaptive grid of video cards, in the order and of the choice
/// Settings › YouTube holds (`HomeLayout`, the iPhone's and iPad's too,
/// ADR-0081).
///
/// The categories are a row of buttons right above the grid, or a rail of
/// videos each. A button puts its category's videos in the grid's place until
/// All is picked again; what is above the row, and the row, stay where they are.
struct YouTubeHomeView: View {
    let viewModel: YouTubeHomeViewModel

    @State private var settings = SettingsManager.shared
    @State private var homeSettings = MacHomeSettings.shared
    @State private var topics = HomeTopics()
    /// The category picked from the buttons. None is the feed itself.
    @State private var pickedCategoryID: String?

    /// View → Zoom In / Zoom Out scale the cards, not the rest of the app.
    private var columns: [GridItem] {
        YouTubeGridZoom.columns(zoom: self.settings.youtubeGridZoom)
    }

    private var railCardWidth: CGFloat {
        YouTubeGridZoom.railCardWidth(zoom: self.settings.youtubeGridZoom)
    }

    private var thumbnailSize: CGSize {
        YouTubeGridZoom.thumbnailSize(zoom: self.settings.youtubeGridZoom)
    }

    var body: some View {
        Group {
            switch self.viewModel.loadingState {
            case .idle, .loading:
                self.loadingGrid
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
                if self.viewModel.sections.isEmpty,
                   self.viewModel.videos.isEmpty,
                   !self.viewModel.hasMoreVideos,
                   !self.viewModel.hasMoreTopicRails,
                   !self.viewModel.isLoadingTopicRails
                {
                    ContentUnavailableView {
                        Label(String(localized: "No recommendations yet"), systemImage: "play.rectangle")
                    } description: {
                        Text("Watch some videos to build your feed.", comment: "Empty YouTube home feed description")
                    }
                } else {
                    // Route to feedContent when there is anything to show OR more
                    // pages remain — feedContent hosts the pagination sentinel,
                    // which must mount so loadMore() can fetch the next page even
                    // when the first render has no renderable rails/videos yet.
                    self.feedContent
                }
            }
        }
        .overlay(alignment: .top) {
            YouTubeFeedbackToastOverlay(viewModel: self.viewModel)
        }
        .navigationTitle(Text("Home", comment: "YouTube home feed title"))
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.homeGrid)
        // Key on the view-model identity, not a bare `.task`. On cold launch the
        // account resolves after first paint and `resetForAccountChange()` swaps
        // in a fresh view model; a bare `.task` would not re-fire for that
        // property swap, leaving the new (idle) model stuck on the skeleton until
        // a navigation changed the view identity. Re-keying reloads the new model
        // immediately. (Same shape as YouTubeExploreView.)
        .task(id: ObjectIdentifier(self.viewModel)) {
            await self.viewModel.load()
        }
        .youtubePageRefreshable {
            await self.viewModel.refresh()
        }
    }

    /// The buttons choose what stands in the grid's place. With no grid to go
    /// back to (it is turned off, or YouTube recommends nothing: the Guest's
    /// Home is rails only), the categories stay rails.
    private var showsCategoryButtons: Bool {
        // Read here so a change in Settings redraws Home.
        self.homeSettings.categoriesAsButtons
            && HomeLayout.offersButtons(parts: self.settings.shownHomeParts)
            && !self.viewModel.videos.isEmpty
    }

    /// Home's parts in Settings' order. The ScrollView track stays
    /// edge-to-edge so rails slide under the floating glass sidebar; each rail
    /// and the grid restore their own resting inset.
    ///
    /// The grid publishes first (fast cached feed) and the rails arrive a moment
    /// later (slow topic/history browses). Animating on the rails' identities
    /// makes them fade in and the grid ease down, so the late arrival reads as
    /// intentional motion instead of an abrupt snap.
    private var feedContent: some View {
        let asButtons = self.showsCategoryButtons
        let categories = asButtons ? HomeCategory.all(sections: self.viewModel.sections, topics: self.viewModel.topicChips) : []
        let picked = categories.first { $0.id == self.pickedCategoryID }
        let layout = HomeLayout(
            parts: self.settings.shownHomeParts,
            categoriesAsButtons: asButtons,
            hasPickedCategory: picked != nil
        )
        return ScrollView {
            LazyVStack(alignment: .leading, spacing: Self.feedSpacing) {
                YouTubeTabPageTitle(tab: .home)
                    .padding(.horizontal, DetailContentLayout.horizontalInset)
                    // The rails' 32 pt spacing is for rail to rail; a title
                    // sits 16 pt above what it names, as on the other pages.
                    .padding(.bottom, -16)

                ForEach(layout.blocks, id: \.self) { block in
                    switch block {
                    case .continueWatching:
                        if let rail = self.viewModel.sections.first(where: { $0.kind == .continueWatching }) {
                            self.sectionRail(rail)
                                // Its last line of text as far above the buttons as they are
                                // above the grid (`HomeLayout.categoryButtonsGap`).
                                .padding(.bottom, layout.hasRailAboveButtons && !categories.isEmpty ? -Self.railPullUp(rail.videos) : 0)
                                .transition(.opacity)
                        }
                    case .categoryRows:
                        self.categoryRails
                    case .categoryButtons:
                        if !categories.isEmpty {
                            YouTubeHomeCategoryButtons(categories: categories, pickedID: picked?.id) { category in
                                self.pickedCategoryID = category?.id
                            }
                            // The row belongs to the grid under it.
                            .padding(.bottom, HomeLayout.categoryButtonsGap - Self.feedSpacing)
                        }
                    case .recommendations:
                        // Render the grid whenever there are flat videos OR more pages
                        // to fetch. The pagination sentinel lives inside the grid, so
                        // gating the whole grid on a non-empty `videos` would strand the
                        // continuation when the first page's flat videos are all shelf
                        // videos (filtered out) but more pages remain.
                        if !self.viewModel.videos.isEmpty || self.viewModel.hasMoreVideos {
                            self.forYouGrid(showsHeading: !asButtons)
                        }
                    case .pickedCategory:
                        if let picked {
                            self.categoryVideos(picked)
                                .id(picked.id)
                                .transition(.opacity)
                        }
                    }
                }
            }
            .padding(.vertical, 20)
            // Key on the rail identities (the array isn't Equatable). When the
            // late rails land, this animates their insertion and the grid's
            // downward shift in one smooth move.
            .animation(AppAnimation.smooth, value: self.viewModel.sections.map(\.id))
            .animation(AppAnimation.smooth, value: picked?.id)
            .animation(AppAnimation.smooth, value: layout)
        }
        .task(id: picked) {
            if let picked {
                await self.topics.load(picked, client: self.viewModel.client)
            }
        }
        // A new feed has topics of its own: the old ones' tokens ask for nothing any more.
        .onChange(of: self.viewModel.topicChips.map(\.continuation)) {
            self.topics.reset()
        }
    }

    /// Every category as a rail of videos, and the topics still to load.
    @ViewBuilder
    private var categoryRails: some View {
        ForEach(self.viewModel.sections.filter { $0.kind != .continueWatching }) { section in
            self.sectionRail(section)
                .transition(.opacity)
        }

        if self.viewModel.hasMoreTopicRails || self.viewModel.isLoadingTopicRails {
            LoadMoreFooter(
                isLoading: self.viewModel.isLoadingTopicRails,
                title: "Load more topics",
                loadingTitle: "Loading topics...",
                autoLoad: true,
                autoLoadTrigger: self.viewModel.sections.count
            ) {
                await self.viewModel.loadMoreTopicRails()
            }
            .transition(.opacity)
        }
    }

    /// A picked category's videos, in the grid's place: its rail's when the
    /// feed loaded one, or else asked for when it was picked (`HomeTopics`).
    @ViewBuilder
    private func categoryVideos(_ category: HomeCategory) -> some View {
        if let loaded = self.viewModel.sections.first(where: { $0.id == category.id })?.videos ?? self.topics.videos[category.id] {
            // The model's own rails come filtered; a topic asked for by name doesn't.
            let videos = self.viewModel.withoutDismissed(loaded)
            if videos.isEmpty {
                ContentUnavailableView(String(localized: "Nothing here right now"), systemImage: "square.grid.2x2")
                    .frame(maxWidth: .infinity)
            } else {
                LazyVGrid(columns: self.columns, spacing: 20) {
                    ForEach(videos) { video in
                        NavigationLink(value: YouTubeRoute.watch(video)) {
                            VideoCard(video: video, thumbnailSize: self.thumbnailSize)
                        }
                        .buttonStyle(.interactiveCard)
                        .youtubeVideoContextMenu(for: video) { action in
                            self.sendFeedback(action, for: video)
                        }
                    }
                }
                .padding(.horizontal, DetailContentLayout.horizontalInset)
            }
        } else if case let .error(error) = self.topics.state(for: category) {
            ErrorView(title: error.title, message: error.message, isRetryable: error.isRetryable) {
                Task {
                    await self.topics.load(category, client: self.viewModel.client)
                }
            }
            .frame(maxWidth: .infinity)
        } else {
            self.skeletonGrid
                .padding(.horizontal, DetailContentLayout.horizontalInset)
        }
    }

    /// A single horizontal rail of video cards with a title header.
    private func sectionRail(_ section: YouTubeHomeSection) -> some View {
        CarouselShelfSection(
            accessibilityLabel: section.title,
            items: section.videos,
            itemAlignment: .top,
            contentInset: DetailContentLayout.horizontalInset
        ) {
            Text(section.title)
                .font(.title2)
                .fontWeight(.semibold)
        } itemContent: { video in
            NavigationLink(value: YouTubeRoute.watch(video)) {
                // VideoCard has no intrinsic width; pin it for the horizontal
                // LazyHStack (matches the music video card width).
                VideoCard(video: video, thumbnailSize: self.thumbnailSize, isInShelf: true)
                    .frame(width: self.railCardWidth)
            }
            .buttonStyle(.interactiveCard)
            .youtubeVideoContextMenu(for: video) { action in
                self.sendFeedback(action, for: video)
            }
        }
    }

    /// How far Continue Watching is pulled up toward the category buttons under it. A rail card's
    /// details are 11 pt lines 3 pt apart (`VideoCard`), and the room it keeps for the views and
    /// the date is one of them.
    private static func railPullUp(_ videos: [YouTubeVideo]) -> CGFloat {
        let font = NSFont.systemFont(ofSize: 11)
        let lineHeight = font.ascender - font.descender + font.leading
        return HomeLayout.pullUpOfRailAboveButtons(
            videos: videos,
            stackSpacing: Self.feedSpacing,
            emptyLine: 3 + lineHeight,
            descent: -font.descender
        )
    }

    /// Between Home's rows.
    private static let feedSpacing: CGFloat = 32

    /// The flat "For you" recommendation grid with infinite-scroll pagination.
    private func forYouGrid(showsHeading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            // Show the heading only when there are rails above it AND grid
            // videos to label; an empty grid (just the pagination sentinel)
            // should not show a dangling "For you" title. Under the category
            // buttons, All names it.
            if showsHeading, !self.viewModel.sections.isEmpty, !self.viewModel.videos.isEmpty {
                Text("For you", comment: "YouTube home recommendation grid heading")
                    .font(.title2)
                    .fontWeight(.semibold)
                    .padding(.horizontal, DetailContentLayout.horizontalInset)
            }

            LazyVGrid(columns: self.columns, spacing: 20) {
                ForEach(self.viewModel.videos) { video in
                    NavigationLink(value: YouTubeRoute.watch(video)) {
                        VideoCard(video: video, thumbnailSize: self.thumbnailSize)
                    }
                    .buttonStyle(.interactiveCard)
                    .youtubeVideoContextMenu(for: video) { action in
                        self.sendFeedback(action, for: video)
                    }
                }

                if self.viewModel.hasMoreVideos {
                    ProgressView()
                        .controlSize(.small)
                        .gridCellColumns(1)
                        .task(id: "\(self.viewModel.videos.count)-\(self.viewModel.paginationCursorGeneration)") {
                            await self.viewModel.loadMore()
                        }
                }
            }
            // Vertical grid insets its resting content; rails above keep their
            // own edge-to-edge track so they slide under the glass sidebar.
            .padding(.horizontal, DetailContentLayout.horizontalInset)
        }
        // Warm the first screenful of thumbnails as soon as the grid publishes
        // so they decode ahead of scroll instead of popping in one-by-one. Keyed
        // on the first batch's IDs so a fresh load re-warms; ImageCache.prefetch
        // caps concurrency and skips already-cached URLs.
        .task(id: self.firstThumbnailBatchKey) {
            let urls = self.viewModel.videos.prefix(12).compactMap(\.thumbnailURL)
            guard !urls.isEmpty else { return }
            await ImageCache.shared.prefetch(
                urls: Array(urls),
                targetSize: CGSize(width: 320, height: 180)
            )
        }
    }

    private func sendFeedback(_ action: YouTubeFeedbackAction, for video: YouTubeVideo) {
        Task {
            await self.viewModel.sendFeedback(action, for: video)
        }
    }

    /// Identity for the prefetch task: the first batch of grid video IDs. Drives
    /// a re-warm when the grid's first page changes (a fresh load), not on every
    /// pagination append.
    private var firstThumbnailBatchKey: String {
        self.viewModel.videos.prefix(12).map(\.videoId).joined(separator: ",")
    }

    private var loadingGrid: some View {
        ScrollView {
            self.skeletonGrid
                .padding(.vertical, 20)
                .detailScrollContentInset()
        }
        .disabled(true)
    }

    /// Cards still to come: the feed's, or a picked category's.
    private var skeletonGrid: some View {
        LazyVGrid(columns: self.columns, spacing: 20) {
            ForEach(0 ..< 12, id: \.self) { _ in
                VStack(alignment: .leading, spacing: 8) {
                    SkeletonView.rectangle(cornerRadius: CornerRadius.medium)
                        .aspectRatio(16 / 9, contentMode: .fit)
                        .frame(maxWidth: .infinity)
                    SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                        .frame(width: 220, height: 12)
                    SkeletonView.rectangle(cornerRadius: CornerRadius.badge)
                        .frame(width: 140, height: 10)
                }
            }
        }
    }
}

// MARK: - YouTubeHomeCategoryButtons

/// YouTube's categories as a row of glass buttons, All first (`ChoiceChip`,
/// the iPhone's and iPad's too). A row longer than the window scrolls
/// sideways, with the rails' arrows for a mouse. To VoiceOver it is one group
/// named Categories, with the picked button marked selected.
private struct YouTubeHomeCategoryButtons: View {
    let categories: [HomeCategory]
    let pickedID: String?
    let pick: (HomeCategory?) -> Void

    var body: some View {
        CarouselShelf(
            accessibilityLabel: String(localized: "Categories"),
            contentInset: DetailContentLayout.horizontalInset
        ) {
            HStack(spacing: 8) {
                ChoiceChip(title: String(localized: "All"), isPicked: self.pickedID == nil) {
                    self.pick(nil)
                }
                .accessibilityIdentifier(AccessibilityID.YouTubeContent.homeCategoryAll)
                // The tour points at the first button: the row runs past the window's edge
                // with a real feed, so its middle is some button or none.
                .tourAnchor(.homeCategories)
                ForEach(self.categories) { category in
                    ChoiceChip(title: category.title, isPicked: category.id == self.pickedID) {
                        self.pick(category)
                    }
                }
            }
            // Room for the glass's own shadow, which the scroll view would cut.
            .padding(.vertical, 6)
        }
        .padding(.vertical, -6)
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.homeCategories)
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let homeGrid = "youtubeContent.homeGrid"
    static let homeCategories = "youtubeContent.homeCategories"
    static let homeCategoryAll = "youtubeContent.homeCategoryAll"
}
