import SwiftUI

// MARK: - ChannelScreen

/// A channel: its banner, name and Subscribe button over its tabs of videos, Shorts and playlists.
///
/// The navigation bar names the channel only while the page does not: the page's own name stands
/// right under the bar, and the two read as one name written twice.
struct ChannelScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    let channelId: String
    let name: String?

    @State private var viewModel: YouTubeChannelViewModel?
    /// What the subscription was last read for: coming back to the page asks nothing again.
    @State private var readSubscriptionKey: SubscriptionKey?
    /// How far down the screen the navigation bar reaches.
    @State private var barBottom: CGFloat = 0
    /// The name on the page has gone up under the navigation bar.
    @State private var nameIsUnderBar = false

    var body: some View {
        RefreshableScrollView {
            await self.viewModel?.refresh()
        } content: {
            if let viewModel = self.viewModel {
                if let detail = viewModel.detail {
                    ChannelContent(viewModel: viewModel, detail: detail, barBottom: self.barBottom) { isUnderBar in
                        self.nameIsUnderBar = isUnderBar
                    }
                } else {
                    PageStateView(state: viewModel.loadingState, isEmpty: true) {
                        await viewModel.refresh()
                    } empty: {
                        ContentUnavailableView(String(localized: "Nothing to show"), systemImage: "person.crop.rectangle")
                    }
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            // The scroll view's own frame starts where the bar ends: it is the page in it that
            // goes up under the bar. With the bar's height added to it the line stood a bar
            // lower, the name was above it from the start, and the bar named the channel always.
            proxy.frame(in: .global).minY
        } action: { bottom in
            self.barBottom = bottom
        }
        .arrives(self.viewModel?.detail != nil)
        .navigationTitle(self.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text(self.title)
                    .font(.headline)
                    .lineLimit(1)
                    .opacity(self.showsBarTitle ? 1 : 0)
                    .animation(.smooth(duration: 0.2), value: self.showsBarTitle)
                    .accessibilityAddTraits(.isHeader)
                    .accessibilityHidden(!self.showsBarTitle)
            }
            // No glass of the bar's under a title that is not shown.
            .sharedBackgroundVisibility(.hidden)
        }
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubeChannelViewModel(channelId: self.channelId, client: self.services.youtubeClient)
            }
            // Coming back from a video keeps what is loaded.
            if self.viewModel?.detail == nil {
                await self.viewModel?.load()
            }
        }
        .onChange(of: self.viewModel?.detail != nil, initial: true) { _, isIn in
            if isIn {
                self.openVideosTab()
            }
        }
        // Whether the account follows the channel, and its bell: read once the page is in, and
        // again after any change to the subscription, made here or on a video's page. YouTube
        // starts a channel subscribed to anew at its own bell.
        .task(id: self.subscriptionKey) {
            guard let key = self.subscriptionKey, key.hasPersonalAccount, key.loadCount > 0,
                  key != self.readSubscriptionKey
            else { return }
            await self.viewModel?.loadSubscription()
            if !Task.isCancelled {
                self.readSubscriptionKey = key
            }
        }
    }

    private var title: String {
        self.viewModel?.detail?.channel.name ?? self.name ?? String(localized: "Channel")
    }

    /// The page opens on Videos. Home is not listed, since it repeats the start of Videos, and
    /// with no tab picked none was marked in the row, and the list under it had no order to
    /// pick and ended with the channel's first page.
    private func openVideosTab() {
        guard let viewModel = self.viewModel, viewModel.selectedTab == nil,
              let videos = viewModel.detail?.tabs.first(where: { $0.kind == .videos })
        else { return }
        // Not the view's own task: leaving for a video must not cut the tab's first page short.
        Task { await viewModel.select(videos) }
    }

    /// Before the page has loaded, and once its name has gone up under the bar.
    private var showsBarTitle: Bool {
        self.nameIsUnderBar || self.viewModel?.detail == nil
    }

    private var subscriptionKey: SubscriptionKey? {
        guard let viewModel = self.viewModel else { return nil }
        return SubscriptionKey(
            hasPersonalAccount: self.authService.hasPersonalAccount,
            loadCount: viewModel.loadCount,
            changeCount: YouTubeChannelSubscriptions.shared.changeCounts[viewModel.channelId, default: 0]
        )
    }

    private struct SubscriptionKey: Hashable {
        let hasPersonalAccount: Bool
        let loadCount: Int
        let changeCount: Int
    }
}

// MARK: - ChannelContent

private struct ChannelContent: View {
    @Environment(AuthService.self) private var authService

    let viewModel: YouTubeChannelViewModel
    let detail: YouTubeChannelDetail
    /// How far down the screen the navigation bar reaches.
    let barBottom: CGFloat
    /// Called as the channel's name goes up under the navigation bar, and as it comes back.
    let nameWentUnderBar: (Bool) -> Void

    @State private var showsAbout = false

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            self.header
            // One tab alone needs no row, unless its videos can be put in another order.
            if self.listedTabs.count > 1 || self.sortOptions.count > 1 {
                self.tabBar
            }
            self.tabContent
        }
        .padding(.bottom, 12)
        .sheet(isPresented: self.$showsAbout) {
            ChannelAboutSheet(viewModel: self.viewModel, detail: self.detail)
                .presentationDetents([.medium, .large])
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let banner = self.detail.header.bannerURL {
                Color.clear
                    .aspectRatio(6.2, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: banner)
                    }
                    .clipShape(.rect(cornerRadius: 14))
            }
            HStack(alignment: .center, spacing: 14) {
                ChannelAvatar(url: self.detail.channel.thumbnailURL, size: 72)
                VStack(alignment: .leading, spacing: 3) {
                    Text(self.detail.channel.name)
                        .font(.title2.weight(.bold))
                        .onGeometryChange(for: Bool.self) { [barBottom = self.barBottom] proxy in
                            proxy.frame(in: .global).maxY < barBottom
                        } action: { isUnderBar in
                            self.nameWentUnderBar(isUnderBar)
                        }
                    // The handle on a line of its own and the counts on the next: as one text
                    // they broke where the screen ended, a dot left hanging at the line's end.
                    if let handle = self.handle {
                        Text(handle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if !self.counts.isEmpty {
                        Text(self.counts.joined(separator: " · "))
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            self.descriptionLine
            self.linksLine
            self.subscription
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }

    /// The page's one wide button, and the bell beside it once the channel is subscribed to.
    @ViewBuilder
    private var subscription: some View {
        if self.authService.hasPersonalAccount, let isSubscribed = self.viewModel.isSubscribed {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    SubscribeButton(isSubscribed: isSubscribed, channelName: self.detail.channel.name, isWide: true) {
                        await self.viewModel.setSubscribed(!isSubscribed)
                    }
                    if let preference = self.viewModel.notificationPreference {
                        ChannelNotificationsMenu(preference: preference) { option in
                            HapticService.toggle()
                            Task { await self.viewModel.setNotificationPreference(option) }
                        }
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                    }
                }
            }
            .animation(.snappy(duration: 0.25), value: self.viewModel.notificationPreference != nil)
        }
    }

    /// The description's first lines. Where YouTube has an About panel for the channel, they
    /// open it, with YouTube's own "more" after them.
    @ViewBuilder
    private var descriptionLine: some View {
        let header = self.detail.header
        if let text = header.descriptionPreview ?? self.detail.channel.descriptionSnippet, !text.isEmpty {
            if header.aboutContinuation != nil {
                Button {
                    self.showsAbout = true
                } label: {
                    // "more" at the end of the text's last line, not on a line of its own.
                    HStack(alignment: .lastTextBaseline, spacing: 6) {
                        Text(text)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        Text(self.moreText)
                            .fontWeight(.semibold)
                            .foregroundStyle(.primary)
                            .fixedSize()
                    }
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressableRow)
                .accessibilityLabel(String(localized: "About"))
                .accessibilityValue(text)
            } else {
                Text(text)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
        }
    }

    /// "more" from YouTube's "...more", without the dots.
    private var moreText: String {
        let trimmed = self.detail.header.descriptionMoreText?
            .trimmingCharacters(in: CharacterSet(charactersIn: ".…").union(.whitespaces))
        guard let trimmed, !trimmed.isEmpty else { return String(localized: "More") }
        return trimmed
    }

    /// The channel's first link, and "and 7 more links", which opens the About panel.
    @ViewBuilder
    private var linksLine: some View {
        let header = self.detail.header
        if let link = header.primaryLink {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Image(systemName: "link")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Link(destination: link.url) {
                    Text(link.title)
                        .lineLimit(1)
                }
                .tint(PackageResourceLookup.brandAccent)
                if let more = header.moreLinksText, header.aboutContinuation != nil {
                    Button(more) {
                        self.showsAbout = true
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                }
            }
            .font(.footnote)
        }
    }

    /// The handle, then what YouTube lists under the name (subscribers, videos), each once.
    private var facts: [String] {
        var seen = Set<String>()
        return ([self.detail.channel.handle] + self.detail.header.metadataParts + [self.detail.channel.subscriberCountText])
            .compactMap(\.self)
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var handle: String? {
        self.facts.first { $0.hasPrefix("@") }
    }

    /// Subscribers and videos: the facts that are not the handle.
    private var counts: [String] {
        self.facts.filter { !$0.hasPrefix("@") }
    }

    /// The tabs this page can show: Home repeats the first page of Videos.
    private var listedTabs: [YouTubeChannelTab] {
        self.detail.tabs.filter { $0.kind != .home }
    }

    /// The orders the videos of the tab in use can be put in.
    private var sortOptions: [YouTubeChannelSortOption] {
        guard let tab = self.selectedTab, let page = self.viewModel.page(for: tab) else { return [] }
        return page.sortOptions
    }

    /// The tabs, and at the row's end the order the videos of the one in use are in.
    private var tabBar: some View {
        let sorts = self.sortOptions
        return ChannelTabBar(tabs: self.listedTabs, selectedID: self.selectedTab?.id) { tab in
            Task { await self.viewModel.select(tab) }
        } trailing: {
            if sorts.count > 1 {
                self.sortMenu(sorts)
                    .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: sorts.count > 1)
    }

    /// The filters a channel offers for the tab, a chip each.
    private func filterChips(_ options: [YouTubeChannelFilterOption]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(options) { option in
                    Chip(title: option.title, isSelected: option.isSelected) {
                        Task { await self.viewModel.selectFilter(option) }
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        // The chips reach to 44 points for the finger; the row keeps the height of what shows.
        .padding(.vertical, -Chip.reach)
    }

    /// Latest, Popular, Oldest: the one in use, in words, and the others in its menu.
    private func sortMenu(_ options: [YouTubeChannelSortOption]) -> some View {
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
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.arrow.down")
                    .imageScale(.small)
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text(selectedTitle)
                    .lineLimit(1)
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(.primary)
            .frame(minHeight: ChannelTabMetrics.height)
            .padding(.leading, 12)
            .padding(.trailing, 16)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "Sort Order"))
        .accessibilityValue(selectedTitle)
    }

    private static let pickAnimation = Animation.smooth(duration: 0.25)

    private var selectedTab: YouTubeChannelTab? {
        if let selected = self.viewModel.selectedTab, selected.kind != .home {
            return selected
        }
        return nil
    }

    @ViewBuilder
    private var tabContent: some View {
        if let tab = self.selectedTab {
            if let page = self.viewModel.page(for: tab) {
                // A sort or filter just picked: it is marked as picked already, and what is
                // listed belongs to the pick before it until the new videos come.
                let isApplyingPick = self.viewModel.isApplyingPick(for: tab)
                if !page.filterOptions.isEmpty {
                    self.filterChips(page.filterOptions)
                }
                VStack(alignment: .leading, spacing: 18) {
                    if !page.playlists.isEmpty {
                        VStack(spacing: 14) {
                            ForEach(page.playlists) { playlist in
                                PlaylistRow(playlist: playlist)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                    if page.videos.isEmpty, page.shorts.isEmpty, page.playlists.isEmpty {
                        ContentUnavailableView(String(localized: "No videos"), systemImage: "play.rectangle")
                    } else {
                        if !page.videos.isEmpty {
                            VideoGrid(videos: page.videos) {
                                await self.viewModel.loadMore()
                            }
                        }
                        // Shorts as the tall pictures they are, as on the Mac (`YouTubeShortCard`),
                        // and not cut to a video's 16:9. The next page is the spinner's to ask for.
                        // In a window with the Mac's player bar they follow the grid's zoom.
                        if !page.shorts.isEmpty {
                            let zoom = PlayerBarPlace.shared.hasPlayerBar ? SettingsManager.shared.youtubeGridZoom : YouTubeGridZoom.standard
                            LazyVGrid(columns: YouTubeGridZoom.shortsColumns(zoom: zoom), alignment: .leading, spacing: 20) {
                                ForEach(page.shorts) { short in
                                    ShortCard(video: short)
                                }
                            }
                            .padding(.horizontal, 16)
                        }
                    }
                    self.nextPage(after: page.continuation)
                }
                .allowsHitTesting(!isApplyingPick)
                // Only the dimming and the spinner are animated: the videos change at once.
                .animation(Self.pickAnimation) { list in
                    list.opacity(isApplyingPick ? 0.35 : 1)
                }
                .overlay(alignment: .top) {
                    ZStack {
                        if isApplyingPick {
                            ProgressView()
                                .controlSize(.large)
                                .padding(.top, 32)
                                .transition(.opacity)
                        }
                    }
                    .animation(Self.pickAnimation, value: isApplyingPick)
                }
            } else if let error = self.viewModel.tabErrors[tab.params] {
                PageStateView(state: .error(error), isEmpty: true) {
                    await self.viewModel.select(tab)
                } empty: {
                    EmptyView()
                }
            } else if tab.kind == .videos, !self.detail.videos.isEmpty {
                // The tab the page opens on, until its own first page is in: what the channel's
                // first page lists, and no spinner on a page that has just arrived.
                VideoGrid(videos: self.detail.videos)
            } else {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 160)
            }
        } else {
            // Before a tab is picked: what the channel's own first page lists.
            VideoGrid(videos: self.detail.videos)
        }
    }
}

// MARK: - Next Page

private extension ChannelContent {
    /// The end of a tab that has more to it: a spinner that asks for the next page while it
    /// is in sight, once per page token, and Try Again after a page that failed. The videos
    /// ask too, a few before the end; playlists have only this.
    @ViewBuilder
    func nextPage(after token: String?) -> some View {
        if let token {
            if self.viewModel.hasLoadMoreFailed {
                Button(String(localized: "Try Again")) {
                    Task { await self.viewModel.retryLoadMore() }
                }
                .buttonStyle(.glass)
                .frame(maxWidth: .infinity)
            } else {
                NextPageSpinner(token: token) {
                    await self.viewModel.loadMore()
                }
            }
        }
    }
}

// MARK: - ShortCard

/// A short in a channel's grid: its tall picture over its title and views.
private struct ShortCard: View {
    @Environment(AppRouter.self) private var router

    let video: YouTubeVideo

    var body: some View {
        Button {
            self.router.open(video: self.video)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                // The 9:16 frame first and the picture filling it, so a wide thumbnail is cut to
                // it and doesn't spill over its neighbours.
                Color.clear
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: self.video.thumbnailURL, targetSize: CGSize(width: 270, height: 480))
                    }
                    .clipShape(.rect(cornerRadius: 14))
                Text(self.video.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let views = self.video.viewCountText {
                    Text(views)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .contextMenu {
            VideoMenuItems(video: self.video)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}

// MARK: - NextPageSpinner

/// The spinner at a tab's end. It asks only while it is in sight: the block it stands in is
/// not lazy, so its task alone started with the tab's first page, far below the screen, and
/// each page's token asked for the next, to the channel's last video.
private struct NextPageSpinner: View {
    /// The page to ask for. A new one asks again if the spinner is still in sight.
    let token: String
    let load: () async -> Void

    @State private var isInSight = false

    var body: some View {
        ProgressView()
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .onScrollVisibilityChange(threshold: 0.1) { isInSight in
                self.isInSight = isInSight
            }
            .task(id: Request(token: self.token, isInSight: self.isInSight)) {
                guard self.isInSight else { return }
                // A page that has just come pushes the spinner down the list, and word that it
                // is out of sight comes a moment after the page's token: wait for that word, so
                // the page that came does not ask for the next.
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled else { return }
                await self.load()
            }
    }

    private struct Request: Equatable {
        let token: String
        let isInSight: Bool
    }
}

// MARK: - ChannelTabMetrics

private enum ChannelTabMetrics {
    /// The least height of the tabs' row: what a finger needs. Larger text makes it higher.
    static let height: CGFloat = 44
}

// MARK: - ChannelTabBar

/// A channel's tabs as words in a row over a hairline, with a line of the app's color under the
/// one in use; the line slides to the next one picked. At the row's end stands what the caller
/// puts there: the order the tab's videos are in.
///
/// Words, and not capsules: the page's capsule is Subscribe.
private struct ChannelTabBar<Trailing: View>: View {
    let tabs: [YouTubeChannelTab]
    let selectedID: String?
    let select: (YouTubeChannelTab) -> Void
    @ViewBuilder let trailing: Trailing

    @Namespace private var line

    var body: some View {
        HStack(spacing: 0) {
            // Sideways, for a channel with more tabs than the screen is wide.
            ScrollView(.horizontal) {
                HStack(spacing: 24) {
                    ForEach(self.tabs) { tab in
                        self.button(for: tab)
                    }
                }
                .padding(.horizontal, 16)
                .animation(.snappy(duration: 0.3), value: self.selectedID)
            }
            .scrollIndicators(.hidden)
            // A tab that goes on under what stands at the row's end fades out before it.
            .mask {
                HStack(spacing: 0) {
                    Rectangle()
                    LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing)
                        .frame(width: 16)
                }
            }
            self.trailing
        }
        .background(alignment: .bottom) {
            Divider()
        }
    }

    private func button(for tab: YouTubeChannelTab) -> some View {
        let isSelected = tab.id == self.selectedID
        return Button {
            self.select(tab)
        } label: {
            Text(tab.title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isSelected ? .primary : .secondary)
                .frame(minHeight: ChannelTabMetrics.height)
                .overlay(alignment: .bottom) {
                    if isSelected {
                        Capsule()
                            .fill(PackageResourceLookup.brandAccent)
                            .frame(height: 3)
                            .matchedGeometryEffect(id: "line", in: self.line)
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - SubscribeButton

/// Subscribe, or Subscribed with a way back: a small capsule beside a channel's name, or, on the
/// channel's own page, the page's one wide button. The way back asks first, as the Mac's does
/// ("Unsubscribe from X?"): one tap doesn't change the account's subscriptions.
struct SubscribeButton: View {
    let isSubscribed: Bool
    /// The channel, for the question asked before unsubscribing from it.
    var channelName: String?
    /// As wide as it is let be and as high as a bar's control, or as larger text needs: the
    /// channel's own page.
    var isWide = false
    let toggle: () async -> Void

    @State private var isWorking = false
    @State private var isConfirmingUnsubscribe = false

    var body: some View {
        Group {
            if self.isWide {
                Button(action: self.tapped) {
                    self.wideLabel
                }
                .buttonStyle(.plain)
                .disabled(self.isWorking)
            } else {
                Button(action: self.tapped) {
                    Text(self.title)
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(self.isSubscribed ? SubscribeButtonStyle.subscribed : SubscribeButtonStyle.subscribe)
                .disabled(self.isWorking)
            }
        }
        .confirmationDialog(self.question, isPresented: self.$isConfirmingUnsubscribe, titleVisibility: .visible) {
            Button(String(localized: "Unsubscribe"), role: .destructive, action: self.run)
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
    }

    private var question: String {
        guard let channelName, !channelName.isEmpty else { return String(localized: "Unsubscribe") }
        return String(localized: "Unsubscribe from \(channelName)?")
    }

    private func tapped() {
        if self.isSubscribed {
            self.isConfirmingUnsubscribe = true
        } else {
            self.run()
        }
    }

    private var title: String {
        self.isSubscribed ? String(localized: "Subscribed") : String(localized: "Subscribe")
    }

    /// Glass in the app's color while it asks; plain glass with a checkmark once the answer
    /// is yes.
    private var wideLabel: some View {
        HStack(spacing: 6) {
            if self.isSubscribed {
                Image(systemName: "checkmark")
                    .font(.footnote.weight(.bold))
                    .transition(.scale(scale: 0.5).combined(with: .opacity))
                    .accessibilityHidden(true)
            }
            Text(self.title)
        }
        .font(.subheadline.weight(.semibold))
        .foregroundStyle(self.isSubscribed ? Color.primary : Color.white)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, minHeight: BarControl.height)
        .glassEffect(
            self.isSubscribed ? .regular.interactive() : .regular.tint(PackageResourceLookup.brandAccent).interactive(),
            in: .capsule
        )
        .contentShape(.capsule)
        .opacity(self.isWorking ? 0.6 : 1)
        .animation(.snappy(duration: 0.25), value: self.isSubscribed)
        .animation(.snappy(duration: 0.25), value: self.isWorking)
    }

    private func run() {
        guard !self.isWorking else { return }
        self.isWorking = true
        Task {
            await self.toggle()
            self.isWorking = false
        }
    }
}

// MARK: - SubscribeButtonStyle

/// Prominent glass while it offers to subscribe, plain glass once subscribed.
private enum SubscribeButtonStyle: PrimitiveButtonStyle {
    case subscribe
    case subscribed

    func makeBody(configuration: Configuration) -> some View {
        switch self {
        case .subscribe:
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.glassProminent)
        case .subscribed:
            Button(role: configuration.role, action: configuration.trigger) { configuration.label }
                .buttonStyle(.glass)
        }
    }
}
