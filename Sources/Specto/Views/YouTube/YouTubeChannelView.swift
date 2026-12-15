import SwiftUI

// MARK: - YouTubeChannelView

/// A YouTube channel page: header plus the landing-tab video grid.
struct YouTubeChannelView: View {
    @State private var viewModel: YouTubeChannelViewModel

    @State private var gridSettings = SettingsManager.shared
    @Environment(AuthService.self) private var authService

    /// View → Zoom In / Zoom Out scale the cards (YouTubeGridZoom).
    private var columns: [GridItem] {
        YouTubeGridZoom.columns(zoom: self.gridSettings.youtubeGridZoom)
    }

    init(channelId: String, client: any YouTubeClientProtocol) {
        self._viewModel = State(
            initialValue: YouTubeChannelViewModel(channelId: channelId, client: client)
        )
    }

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
                        await self.viewModel.load()
                    }
                }
            case .loaded, .loadingMore:
                if let detail = self.viewModel.detail {
                    self.content(for: detail)
                }
            }
        }
        .navigationTitle(Text(self.viewModel.detail?.channel.name ?? ""))
        .task {
            await self.viewModel.load()
        }
        // Whether the account follows the channel, and its bell: read once
        // the page is in, and again after any subscription change to it
        // (from here, the watch page, or the player bar).
        .task(id: self.subscriptionKey) {
            guard self.subscriptionKey.isReady else { return }
            await self.viewModel.loadSubscription()
        }
        .youtubePageRefreshable {
            await self.viewModel.refresh()
        }
    }

    private var subscriptionKey: SubscriptionKey {
        SubscriptionKey(
            hasLibrary: self.authService.hasLibrary,
            loadCount: self.viewModel.loadCount,
            changeCount: YouTubeChannelSubscriptions.shared.changeCounts[self.viewModel.channelId, default: 0]
        )
    }

    private struct SubscriptionKey: Hashable {
        let hasLibrary: Bool
        let loadCount: Int
        let changeCount: Int

        var isReady: Bool {
            self.hasLibrary && self.loadCount > 0
        }
    }

    private func content(for detail: YouTubeChannelDetail) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                YouTubeChannelHeaderView(
                    detail: detail,
                    viewModel: self.viewModel,
                    allowsSubscribing: self.authService.hasLibrary
                )

                if detail.tabs.count > 1 {
                    HStack(spacing: 12) {
                        self.tabPicker(detail.tabs)
                        self.sortAndFilterMenus
                    }
                } else if self.selectedTabSortOptions != nil || self.selectedTabFilterOptions != nil {
                    // A channel with one section has no chips, but its sorts
                    // and filters still apply.
                    HStack {
                        Spacer()
                        self.sortAndFilterMenus
                    }
                }

                if let tab = self.viewModel.selectedTab, tab.kind != .home {
                    self.tabContent(for: tab)
                } else {
                    self.videoGrid(detail.videos, continuation: nil)
                }
            }
            .padding(.vertical, 20)
            // Edge-to-edge with a resting inset so content extends under the
            // floating glass sidebar.
            .detailScrollContentInset()
        }
    }

    /// Home, Videos, Shorts, Live, Playlists, as the channel names them.
    @ViewBuilder
    private func tabPicker(_ tabs: [YouTubeChannelTab]) -> some View {
        if let firstTab = tabs.first {
            ChipBar(
                String(localized: "Channel Section"),
                selection: Binding(
                    get: { self.viewModel.selectedTab ?? firstTab },
                    set: { tab in
                        Task { await self.viewModel.select(tab) }
                    }
                ),
                options: tabs
            ) { $0.title }
        }
    }

    /// The sorts the tab on screen offers, once its first page is in; shown
    /// beside the tabs.
    private var selectedTabSortOptions: [YouTubeChannelSortOption]? {
        guard let tab = self.viewModel.selectedTab, tab.kind != .home,
              let options = self.viewModel.page(for: tab)?.sortOptions, !options.isEmpty
        else { return nil }
        return options
    }

    /// The filters the tab on screen offers (Members only, Public), on a
    /// channel with memberships; shown after its sorts.
    private var selectedTabFilterOptions: [YouTubeChannelFilterOption]? {
        guard let tab = self.viewModel.selectedTab, tab.kind != .home,
              let options = self.viewModel.page(for: tab)?.filterOptions, !options.isEmpty
        else { return nil }
        return options
    }

    /// The sort chip and, where the channel offers filters, the filter chip,
    /// spaced like the chips beside them.
    private var sortAndFilterMenus: some View {
        HStack(spacing: 8) {
            if let sortOptions = self.selectedTabSortOptions {
                self.sortPicker(sortOptions)
            }
            if let filterOptions = self.selectedTabFilterOptions {
                self.filterMenu(filterOptions)
            }
        }
    }

    @ViewBuilder
    private func tabContent(for tab: YouTubeChannelTab) -> some View {
        if let page = self.viewModel.page(for: tab) {
            VStack(alignment: .leading, spacing: 16) {
                if self.viewModel.loadingTabs.contains(tab.params) {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    switch tab.kind {
                    case .shorts:
                        self.shortsGrid(page.shorts, continuation: page.continuation)
                    case .playlists:
                        self.playlistGrid(page.playlists, continuation: page.continuation)
                    case .home, .videos, .live:
                        self.videoGrid(page.videos, continuation: page.continuation)
                    }
                }
            }
        } else if let error = self.viewModel.tabErrors[tab.params] {
            ErrorView(title: error.title, message: error.message, isRetryable: error.isRetryable) {
                Task { await self.viewModel.select(tab) }
            }
        } else {
            // Starts the tab's load if nothing is loading it (a refresh cut
            // short); a load already running makes this a no-op.
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 40)
                .task(id: tab.params) {
                    await self.viewModel.select(tab)
                }
        }
    }

    /// Latest, Popular, Oldest, as a pull-down chip.
    private func sortPicker(_ options: [YouTubeChannelSortOption]) -> some View {
        let selectedTitle = options.first(where: \.isSelected)?.title ?? options.first?.title ?? ""
        return Menu {
            Picker(String(localized: "Sort Order"), selection: Binding(
                get: { selectedTitle },
                set: { title in
                    guard let option = options.first(where: { $0.title == title }) else { return }
                    Task { await self.viewModel.selectSort(option) }
                }
            )) {
                ForEach(options) { option in
                    Text(option.title).tag(option.title)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            ChipMenuLabel(title: selectedTitle, systemImage: "arrow.up.arrow.down")
        }
        .chipMenuStyle()
        .accessibilityLabel(String(localized: "Sort Order"))
        .accessibilityValue(selectedTitle)
        .help(String(localized: "Sort Order"))
    }

    /// Members only, Public, as a pull-down chip named after the filter in
    /// effect, and filled while one is. They're YouTube's own choices: one at
    /// a time, and picking the one in effect takes it off again.
    private func filterMenu(_ options: [YouTubeChannelFilterOption]) -> some View {
        let selected = options.first(where: \.isSelected)
        return Menu {
            ForEach(options) { option in
                Toggle(option.title, isOn: Binding(
                    get: { option.isSelected },
                    set: { _ in
                        Task { await self.viewModel.selectFilter(option) }
                    }
                ))
                .disabled(option.continuation == nil)
            }
        } label: {
            ChipMenuLabel(
                title: selected?.title ?? String(localized: "Filters"),
                systemImage: "line.3.horizontal.decrease"
            )
        }
        .chipMenuStyle(isActive: selected != nil)
        .accessibilityLabel(String(localized: "Filters"))
        .accessibilityValue(selected?.title ?? "")
        .accessibilityAddTraits(selected != nil ? .isSelected : [])
        .help(String(localized: "Filters"))
        .tourAnchor(.channelFilters)
    }

    @ViewBuilder
    private func videoGrid(_ videos: [YouTubeVideo], continuation: String?) -> some View {
        if videos.isEmpty, continuation == nil {
            ContentUnavailableView {
                Label(String(localized: "No videos"), systemImage: "play.rectangle")
            }
        } else {
            LazyVGrid(columns: self.columns, spacing: 20) {
                ForEach(videos) { video in
                    NavigationLink(value: YouTubeRoute.watch(video)) {
                        VideoCard(video: video, thumbnailSize: YouTubeGridZoom.thumbnailSize(zoom: self.gridSettings.youtubeGridZoom))
                    }
                    .buttonStyle(.interactiveCard)
                    .youtubeVideoContextMenu(for: video)
                }
                self.nextPageSentinel(continuation: continuation)
            }
        }
    }

    @ViewBuilder
    private func shortsGrid(_ shorts: [YouTubeVideo], continuation: String?) -> some View {
        if shorts.isEmpty, continuation == nil {
            ContentUnavailableView {
                Label(String(localized: "No videos"), systemImage: "rectangle.portrait.on.rectangle.portrait.angled")
            }
        } else {
            LazyVGrid(columns: YouTubeGridZoom.shortsColumns(zoom: self.gridSettings.youtubeGridZoom), spacing: 20) {
                ForEach(shorts) { short in
                    NavigationLink(value: YouTubeRoute.watch(short)) {
                        YouTubeShortCard(video: short)
                    }
                    .buttonStyle(.interactiveCard)
                    .youtubeVideoContextMenu(for: short)
                }
                self.nextPageSentinel(continuation: continuation)
            }
        }
    }

    @ViewBuilder
    private func playlistGrid(_ playlists: [YouTubePlaylist], continuation: String?) -> some View {
        if playlists.isEmpty, continuation == nil {
            ContentUnavailableView {
                Label(String(localized: "No Playlists"), systemImage: "list.and.film")
            }
        } else {
            LazyVGrid(columns: self.columns, spacing: 20) {
                ForEach(playlists) { playlist in
                    NavigationLink(value: YouTubeRoute.playlist(playlistId: playlist.playlistId)) {
                        YouTubePlaylistCard(playlist: playlist)
                    }
                    .buttonStyle(.interactiveCard)
                }
                self.nextPageSentinel(continuation: continuation)
            }
        }
    }

    /// Loads the next page as the end of the grid scrolls into view, once
    /// per page token; a failed page waits for Try Again.
    @ViewBuilder
    private func nextPageSentinel(continuation: String?) -> some View {
        if let continuation {
            if self.viewModel.hasLoadMoreFailed {
                Button(String(localized: "Try Again")) {
                    Task { await self.viewModel.retryLoadMore() }
                }
                .compatGlassButton()
            } else {
                ProgressView()
                    .controlSize(.small)
                    .task(id: continuation) {
                        await self.viewModel.loadMore()
                    }
            }
        }
    }
}

// MARK: - YouTubeChannelHeaderView

/// A channel page's header, as youtube.com draws it: the banner, then the
/// avatar beside the name and verified mark, the handle, subscriber and
/// video counts, the description's first line and the first link (both open
/// the About sheet), and Subscribe with the notification bell.
struct YouTubeChannelHeaderView: View {
    let detail: YouTubeChannelDetail
    let viewModel: YouTubeChannelViewModel
    /// Subscribe and the bell need a personal account.
    let allowsSubscribing: Bool

    @State private var isShowingAbout = false
    @State private var isConfirmingUnsubscribe = false

    private static let avatarSize: CGFloat = 120
    /// YouTube's channel banners are about 6.2 times as wide as tall.
    private static let bannerAspectRatio: CGFloat = 6.2

    private var channel: YouTubeChannel {
        self.detail.channel
    }

    private var header: YouTubeChannelHeader {
        self.detail.header
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if let bannerURL = self.header.bannerURL {
                self.banner(bannerURL)
            }

            HStack(alignment: .center, spacing: 20) {
                self.avatar

                VStack(alignment: .leading, spacing: 6) {
                    self.nameRow
                    self.metadataLine
                    self.descriptionLine
                    self.linksLine
                    self.actions
                        .padding(.top, 6)
                }

                Spacer(minLength: 0)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.channelHeader)
        .sheet(isPresented: self.$isShowingAbout) {
            YouTubeChannelAboutSheet(channel: self.channel, header: self.header, viewModel: self.viewModel)
        }
        .confirmationDialog(
            String(localized: "Unsubscribe from \(self.channel.name)?"),
            isPresented: self.$isConfirmingUnsubscribe,
            titleVisibility: .visible
        ) {
            Button(String(localized: "Unsubscribe"), role: .destructive) {
                Task { await self.viewModel.setSubscribed(false) }
            }
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
    }

    private func banner(_ url: URL) -> some View {
        // The frame's ratio comes first and the image fills it from an
        // overlay, so a banner of another shape is cropped, not stretched.
        Color.clear
            .aspectRatio(Self.bannerAspectRatio, contentMode: .fit)
            .frame(maxWidth: .infinity)
            .overlay {
                CachedAsyncImage(url: url, targetSize: CGSize(width: 2120, height: 351)) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Rectangle().fill(.quaternary)
                }
            }
            .clipShape(.rounded(CornerRadius.large))
            .accessibilityHidden(true)
    }

    private var avatar: some View {
        CachedAsyncImage(
            url: self.channel.thumbnailURL,
            targetSize: CGSize(width: Self.avatarSize * 2, height: Self.avatarSize * 2)
        ) { image in
            image
                .resizable()
                .scaledToFill()
        } placeholder: {
            Circle()
                .fill(.quaternary)
                .overlay {
                    Image(systemName: "person.fill")
                        .font(.system(size: 40))
                        .foregroundStyle(.tertiary)
                }
        }
        .frame(width: Self.avatarSize, height: Self.avatarSize)
        .clipShape(.circle)
        .accessibilityHidden(true)
    }

    private var nameRow: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(self.channel.name)
                .font(.system(size: 28, weight: .bold))
                .lineLimit(2)
                .textSelection(.enabled)

            switch self.header.verification {
            case .verified:
                Image(systemName: "checkmark.seal.fill")
                    .font(.system(size: 17))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized: "Verified"))
                    .help(String(localized: "Verified"))
            case .artist:
                Image(systemName: "music.note")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityLabel(String(localized: "Verified"))
                    .help(String(localized: "Verified"))
            case .none:
                EmptyView()
            }
        }
    }

    /// "@handle · 2.65M subscribers · 6K videos", as the page lists them.
    @ViewBuilder
    private var metadataLine: some View {
        let parts = self.header.metadataParts.isEmpty
            ? [self.channel.handle, self.channel.subscriberCountText].compactMap(\.self)
            : self.header.metadataParts
        if !parts.isEmpty {
            Text(parts.joined(separator: " · "))
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .textSelection(.enabled)
        }
    }

    /// The description's first line and "more", which opens the About sheet
    /// (the whole description, links and stats).
    @ViewBuilder
    private var descriptionLine: some View {
        let text = self.header.descriptionPreview ?? self.channel.descriptionSnippet
        if let text, !text.isEmpty {
            if self.header.aboutContinuation != nil {
                Button {
                    self.isShowingAbout = true
                } label: {
                    HStack(alignment: .firstTextBaseline, spacing: 4) {
                        Text(Self.singleLine(text))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Text(self.moreText)
                            .fontWeight(.semibold)
                            .foregroundStyle(.primary)
                            .layoutPriority(1)
                    }
                    .font(.system(size: 13))
                    .frame(maxWidth: 560, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "About"))
                .accessibilityValue(text)
                .accessibilityIdentifier(AccessibilityID.YouTubeContent.channelAboutButton)
            } else {
                Text(text)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .frame(maxWidth: 560, alignment: .leading)
            }
        }
    }

    /// The first link, and "and 7 more links", which opens the About sheet.
    @ViewBuilder
    private var linksLine: some View {
        if let link = self.header.primaryLink {
            HStack(alignment: .firstTextBaseline, spacing: 4) {
                Image(systemName: "link")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Link(destination: link.url) {
                    Text(link.title)
                        .lineLimit(1)
                }
                .help(link.url.absoluteString)
                if let more = self.header.moreLinksText, self.header.aboutContinuation != nil {
                    Button(more) {
                        self.isShowingAbout = true
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .font(.system(size: 13))
        }
    }

    /// Subscribe, or Subscribed and the bell (All, Personalized, None), with
    /// an account; then the channel's audio and captions.
    private var actions: some View {
        HStack(spacing: 8) {
            if self.allowsSubscribing {
                self.subscriptionActions
            }
            YouTubeChannelPlaybackMenu(channelId: self.channel.channelId)
        }
    }

    @ViewBuilder
    private var subscriptionActions: some View {
        let isSubscribed = self.viewModel.isSubscribed
        Button {
            if isSubscribed == true {
                self.isConfirmingUnsubscribe = true
            } else {
                Task { await self.viewModel.setSubscribed(true) }
            }
        } label: {
            Text(isSubscribed == true ? String(localized: "Subscribed") : String(localized: "Subscribe"))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(isSubscribed == true ? AnyShapeStyle(.primary) : AnyShapeStyle(.white))
                // The video page's Subscribe is the same: 13 pt, 16 to the sides, 36 high.
                .padding(.horizontal, 16)
                .frame(height: 36)
                .compatGlass(
                    interactive: true,
                    tint: isSubscribed == true ? nil : PackageResourceLookup.brandAccent,
                    in: Capsule()
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        // Until a watch page has said whether the account follows the
        // channel, a tap could only guess.
        .disabled(isSubscribed == nil)
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.channelSubscribeButton)

        if let preference = self.viewModel.notificationPreference {
            YouTubeNotificationBell(preference: preference) { option in
                Task { await self.viewModel.setNotificationPreference(option) }
            }
        }
    }

    /// "more" from YouTube's "...more", without the dots: the preview line
    /// already ends in an ellipsis where it's cut.
    private var moreText: String {
        let trimmed = self.header.descriptionMoreText?
            .trimmingCharacters(in: CharacterSet(charactersIn: ".…").union(.whitespaces))
        guard let trimmed, !trimmed.isEmpty else { return String(localized: "More") }
        return trimmed
    }

    private static func singleLine(_ text: String) -> String {
        text.split(whereSeparator: \.isNewline).first.map(String.init) ?? text
    }
}

// MARK: - YouTubeChannelAboutSheet

/// A channel's About panel: the whole description, its links, and its stats
/// (subscribers, videos, views, joined, country), as youtube.com shows them.
struct YouTubeChannelAboutSheet: View {
    let channel: YouTubeChannel
    let header: YouTubeChannelHeader
    let viewModel: YouTubeChannelViewModel

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(self.channel.name)
                    .font(.title2.bold())
                    .lineLimit(1)
                Spacer()
                Button(String(localized: "Done")) {
                    self.dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
            .padding(20)

            Divider()

            ScrollView {
                self.content
                    .padding(20)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(width: 520, height: 560)
        .onExitCommand {
            self.dismiss()
        }
        .task {
            await self.viewModel.loadAbout()
        }
        .accessibilityIdentifier(AccessibilityID.YouTubeContent.channelAboutSheet)
    }

    @ViewBuilder
    private var content: some View {
        if let about = self.viewModel.about {
            VStack(alignment: .leading, spacing: 22) {
                if let description = about.description ?? self.channel.descriptionSnippet, !description.isEmpty {
                    self.section(about.descriptionLabel ?? String(localized: "Description")) {
                        Text(YouTubeLinkedText.attributed(description, duration: 0))
                            .font(.system(size: 13))
                            .textSelection(.enabled)
                    }
                }

                if !about.links.isEmpty {
                    self.section(about.linksLabel ?? String(localized: "Links")) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(about.links) { link in
                                self.linkRow(link)
                            }
                        }
                    }
                }

                let info = [about.channelURL].compactMap(\.self) + about.stats
                if !info.isEmpty {
                    self.section(about.moreInfoLabel ?? String(localized: "About")) {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(info, id: \.self) { line in
                                Text(line)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .textSelection(.enabled)
                            }
                        }
                    }
                }
            }
        } else if let error = self.viewModel.aboutError {
            ErrorView(title: error.title, message: error.message, isRetryable: error.isRetryable) {
                Task { await self.viewModel.loadAbout() }
            }
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 60)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.headline)
            content()
        }
    }

    private func linkRow(_ link: YouTubeChannelLink) -> some View {
        Link(destination: link.url) {
            VStack(alignment: .leading, spacing: 2) {
                Text(link.title)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.primary)
                if let displayURL = link.displayURL, displayURL != link.title {
                    Text(displayURL)
                        .font(.system(size: 12))
                        .foregroundStyle(.tint)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .help(link.url.absoluteString)
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let channelHeader = "youtubeContent.channelHeader"
    static let channelSubscribeButton = "youtubeContent.channelSubscribeButton"
    static let channelAboutButton = "youtubeContent.channelAboutButton"
    static let channelAboutSheet = "youtubeContent.channelAboutSheet"
}

// MARK: - YouTubeShortCard

/// A Short in a channel's Shorts grid: its vertical thumbnail, title, and views.
struct YouTubeShortCard: View {
    let video: YouTubeVideo

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // The 9:16 frame comes first and the image fills it from an
            // overlay, so a 16:9 thumbnail is cropped instead of spilling over
            // its neighbours.
            Color.clear
                .aspectRatio(9 / 16, contentMode: .fit)
                .overlay {
                    CachedAsyncImage(
                        url: self.video.thumbnailURL,
                        targetSize: CGSize(width: 270, height: 480)
                    ) { image in
                        image
                            .resizable()
                            .scaledToFill()
                    } placeholder: {
                        Rectangle().fill(.quaternary)
                    }
                }
                .clipShape(.rounded(CornerRadius.medium))

            Text(self.video.title)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.leading)

            if let views = self.video.viewCountText {
                Text(views)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}
