import SwiftUI

// MARK: - SearchScreen

/// Search: videos, channels and playlists, with the searches made before while the field is empty.
/// In a window with the Mac's player bar it also has what the Mac's Search has (`YouTubeSearchView`):
/// YouTube's own filters, the account's YouTube search history, and headings over the results.
struct SearchScreen: View {
    @Environment(AppServices.self) private var services

    @State private var viewModel: YouTubeSearchViewModel?

    var body: some View {
        Group {
            if let viewModel = self.viewModel {
                SearchContent(viewModel: viewModel)
            } else {
                Color.clear
            }
        }
        .navigationTitle(String(localized: "Search"))
        .toolbar {
            ModeToolbarItem()
            NotificationsToolbarItem()
        }
        .navigationBarTitleDisplayMode(.inline)
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubeSearchViewModel(client: self.services.youtubeClient)
            }
        }
    }
}

// MARK: - SearchContent

private struct SearchContent: View {
    @Environment(AppRouter.self) private var router
    @Environment(AuthService.self) private var authService
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @Bindable var viewModel: YouTubeSearchViewModel

    @FocusState private var isFieldFocused: Bool
    @State private var playerBarPlace = PlayerBarPlace.shared
    /// Counts the app's returns to the front, as the Mac's Search counts its activations: the
    /// history is read again then, after Manage on Google's page.
    @State private var activationCount = 0

    /// Google's page for reviewing and deleting YouTube search history, as the Mac's Manage opens.
    private static let manageHistoryURL = URL(string: "https://myactivity.google.com/product/youtube")

    private var hasMacSearch: Bool {
        self.playerBarPlace.hasPlayerBar
    }

    private var isQueryEmpty: Bool {
        self.viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// Something is typed and no search for it was sent yet: a new query, or a sent one edited.
    private var isTyping: Bool {
        !self.isQueryEmpty && self.viewModel.loadingState == .idle
    }

    /// The account's history, read where the Mac reads it: while nothing is searched.
    private var showsAccountHistory: Bool {
        self.hasMacSearch && self.authService.hasPersonalAccount
    }

    var body: some View {
        RefreshableScrollView {
            // The search that stands, asked again; with none, there is nothing to ask for.
            if !self.isQueryEmpty, !self.isTyping {
                await self.viewModel.search()
            }
        } content: {
            LazyVStack(alignment: .leading, spacing: 20) {
                if self.isQueryEmpty || self.isTyping {
                    // While a search is typed and not yet sent, the searches made before that
                    // match it, as on the Mac; and not the spinner of a search nobody sent.
                    self.recentSearches
                } else if self.viewModel.results.isEmpty {
                    PageStateView(state: self.viewModel.loadingState, isEmpty: true) {
                        await self.viewModel.search()
                    } empty: {
                        ContentUnavailableView.search(text: self.viewModel.query)
                    }
                } else {
                    self.results
                }
            }
            .padding(.vertical, 12)
            .arrives(!self.viewModel.results.isEmpty)
        }
        .scrollDismissesKeyboard(.immediately)
        .onChange(of: self.viewModel.query) { _, query in
            if query.isEmpty {
                self.viewModel.cancelSearch()
            }
        }
        // A second tap on Search in the tab bar: straight to typing.
        .onChange(of: self.router.searchFocusRequests) {
            self.isFieldFocused = true
        }
        // The account's search history, loaded while nothing is searched, as on the Mac. A read
        // only: it changes nothing in the account.
        .task(id: AccountHistoryKey(isShown: self.showsAccountHistory && self.isQueryEmpty, activationCount: self.activationCount)) {
            guard self.showsAccountHistory, self.isQueryEmpty else { return }
            await self.viewModel.loadAccountSearchHistory()
        }
        .onChange(of: self.scenePhase) { _, phase in
            if phase == .active {
                self.activationCount += 1
            }
        }
        #if DEBUG
        .task {
            await SearchOnceCheck.searchIfAsked(self.viewModel, router: self.router) {
                self.isFieldFocused = false
            }
        }
        #endif
        .onChange(of: self.viewModel.searchHistoryFailureCount) {
            YouTubeVideoActions.shared.showToast(
                message: String(localized: "Couldn't update YouTube search history."),
                isError: true
            )
        }
        // A bar, and not an inset: the results fade out under the whole of it.
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                SearchField(text: self.$viewModel.query, isFocused: self.$isFieldFocused) {
                    self.isFieldFocused = false
                    Task { await self.viewModel.search() }
                }
                // For as long as a search stands, with results or without: a kind that found
                // nothing leaves the way back to the others.
                if !self.isQueryEmpty, !self.isTyping {
                    self.filterBar
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 10) {
            Picker(String(localized: "Search"), selection: self.$viewModel.selectedFilter) {
                ForEach(YouTubeSearchFilter.allCases) { filter in
                    Text(filter.displayName).tag(filter)
                }
            }
            // Picking a kind searches again by itself (`YouTubeSearchViewModel.selectedFilter`).
            .pickerStyle(.segmented)
            if self.hasMacSearch, !self.viewModel.filterGroups.isEmpty {
                SearchFiltersMenu(viewModel: self.viewModel)
            }
        }
    }

    @ViewBuilder
    private var recentSearches: some View {
        let entries = self.viewModel.visibleRecentSearches
        let account = self.showsAccountHistory ? self.viewModel.visibleAccountSearchHistory : []
        let isLoadingAccount = self.showsAccountHistory && self.viewModel.isLoadingAccountSearchHistory
        if entries.isEmpty, account.isEmpty, !isLoadingAccount {
            if self.isQueryEmpty {
                self.searchPrompt
            }
        } else if !entries.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text(String(localized: "Recent searches"))
                        .font(.headline)
                    Spacer()
                    Button(String(localized: "Clear")) {
                        self.viewModel.clearRecentSearches()
                    }
                    .font(.subheadline)
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 6)
                ForEach(entries, id: \.self) { entry in
                    Button {
                        self.isFieldFocused = false
                        Task { await self.viewModel.search(historyEntry: entry) }
                    } label: {
                        Label(entry, systemImage: "clock.arrow.circlepath")
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 11)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(String(localized: "Remove from search history"), systemImage: "trash", role: .destructive) {
                            self.viewModel.removeRecentSearch(entry)
                        }
                    }
                }
            }
        }
        // Under Specto's own, or alone: the heading of recent searches shows only with some.
        if !account.isEmpty || isLoadingAccount {
            self.accountHistory(account, isLoading: isLoadingAccount)
                .padding(.top, entries.isEmpty ? 0 : 12)
        }
    }

    private var searchPrompt: some View {
        ContentUnavailableView(
            String(localized: "Search YouTube"),
            systemImage: "magnifyingglass",
            description: Text(String(localized: "Find videos, channels, and playlists."))
        )
        .padding(.top, 60)
    }

    /// The account's YouTube search history, as the Mac lists it under Specto's own: Manage opens
    /// Google's page for it, and an entry's menu removes it from the account.
    private func accountHistory(_ entries: [String], isLoading: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(String(localized: "YouTube search history"))
                    .font(.headline)
                Spacer()
                if isLoading {
                    ProgressView()
                } else if let url = Self.manageHistoryURL {
                    Button(String(localized: "Manage")) {
                        // What is deleted there is read again on coming back.
                        self.viewModel.markAccountSearchHistoryStale()
                        self.openURL(url)
                    }
                    .font(.subheadline)
                    .accessibilityHint(String(localized: "Review and delete YouTube search history in your Google Account"))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 6)
            ForEach(entries, id: \.self) { entry in
                Button {
                    self.isFieldFocused = false
                    Task { await self.viewModel.search(historyEntry: entry) }
                } label: {
                    Label(entry, systemImage: "magnifyingglass")
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 11)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .contextMenu {
                    Button(String(localized: "Remove from search history"), systemImage: "trash", role: .destructive) {
                        Task { await self.viewModel.removeAccountSearchHistoryEntry(entry) }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var results: some View {
        let response = self.viewModel.results
        // The Mac's headings, in a wide window: Channels always, Videos and Playlists when All
        // shows them among the others.
        let headsKinds = self.hasMacSearch && self.viewModel.selectedFilter == .all
        if !response.channels.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                if self.hasMacSearch {
                    self.heading(String(localized: "Channels"))
                }
                ForEach(response.channels) { channel in
                    ChannelResultRow(channel: channel)
                }
            }
        }
        if !response.playlists.isEmpty {
            VStack(alignment: .leading, spacing: 14) {
                if headsKinds {
                    self.heading(String(localized: "Playlists"))
                        .padding(.horizontal, -16)
                }
                ForEach(response.playlists) { playlist in
                    PlaylistRow(playlist: playlist)
                }
            }
            .padding(.horizontal, 16)
        }
        if headsKinds, !response.videos.isEmpty {
            self.heading(String(localized: "Videos"))
        }
        // Search's results don't zoom, as on the Mac.
        VideoGrid(videos: response.videos.forFeed, loadMore: {
            await self.viewModel.loadMore()
        }, zooms: false)
        // The grid asks for the next page from its last cards. Results with no videos, Channels
        // or Playlists alone, ask from here, once for each page that came: each has its own token.
        if response.videos.forFeed.isEmpty, let continuation = response.continuation {
            Color.clear
                .frame(height: 1)
                .task(id: continuation) {
                    await self.viewModel.loadMore()
                }
        }
        LoadingMoreFooter(isLoading: self.viewModel.loadingState == .loadingMore)
    }
}

#if DEBUG

    // MARK: - SearchOnceCheck

    /// `-SpectoSearchOnce <query>`, for checking Search's results on an iPad nobody taps
    /// (docs/mobile.md): `-SpectoSearchOnceAt <seconds>` after launch (six unless set) opens
    /// YouTube's Search, which sends that one search, on All with no filter, with the keyboard
    /// put away, and logs what came back: how many channels, videos and playlists, and YouTube's
    /// filter groups with how many options each.
    ///
    /// A signed-in search goes into the account's search history, and into Specto's recent
    /// searches on the device: each run needs the user's OK, for that query.
    @MainActor
    enum SearchOnceCheck {
        private static var hasSearched = false

        private static var query: String? {
            let query = UserDefaults.standard.string(forKey: "SpectoSearchOnce")?.trimmingCharacters(in: .whitespaces)
            return query?.isEmpty == false ? query : nil
        }

        static func openSearchIfAsked(router: AppRouter) async {
            guard self.query != nil else { return }
            let delay = UserDefaults.standard.double(forKey: "SpectoSearchOnceAt")
            do {
                try await Task.sleep(for: .seconds(delay > 0 ? delay : 6))
            } catch {
                return
            }
            guard !SettingsManager.shared.showsMusic else {
                DiagnosticsLogger.ui.info("Test run: no search, YouTube Music is on screen")
                return
            }
            router.openSearch(.search)
        }

        /// Search on screen: the one search of the launch, once the page is up and has taken the
        /// keyboard, which `putKeyboardAway` then puts away so the results show.
        static func searchIfAsked(
            _ viewModel: YouTubeSearchViewModel,
            router: AppRouter,
            putKeyboardAway: () -> Void
        ) async {
            guard let query = self.query, !self.hasSearched else { return }
            do {
                while !router.isShowingSearch(.search) {
                    try await Task.sleep(for: .milliseconds(500))
                }
                try await Task.sleep(for: .seconds(1))
            } catch {
                return
            }
            guard !self.hasSearched, viewModel.query.isEmpty, viewModel.selectedFilter == .all else { return }
            self.hasSearched = true
            putKeyboardAway()
            viewModel.query = query
            await viewModel.search()
            let results = viewModel.results
            DiagnosticsLogger.ui.info(
                "Test run: search results: \(results.channels.count) channels, \(results.videos.count) videos, \(results.playlists.count) playlists"
            )
            if viewModel.filterGroups.isEmpty {
                DiagnosticsLogger.ui.info("Test run: search filter groups: none")
            }
            for group in viewModel.filterGroups {
                let selected = group.options.filter(\.isSelected).map(\.label).joined(separator: ", ")
                DiagnosticsLogger.ui.info(
                    "Test run: search filter group \(group.title, privacy: .public): \(group.options.count) options, in effect: \(selected.isEmpty ? "none" : selected, privacy: .public)"
                )
            }
        }
    }

#endif

// MARK: - AccountHistoryKey

/// When Search reads the account's history: while it's shown, and again on each return to the app.
private struct AccountHistoryKey: Equatable {
    let isShown: Bool
    let activationCount: Int
}

// MARK: - Headings

private extension SearchContent {
    func heading(_ title: String) -> some View {
        Text(title)
            .font(.title3.bold())
            .padding(.horizontal, 16)
            .padding(.bottom, 4)
    }
}

// MARK: - SearchFiltersMenu

/// YouTube's own search filters, as the Mac's `YouTubeSearchFiltersMenu` offers them: Upload
/// date, Duration, Features and the sort, the ones in effect checked, and Clear Filters. Through
/// the same view model, so a filter picked here asks YouTube what the Mac's asks.
private struct SearchFiltersMenu: View {
    let viewModel: YouTubeSearchViewModel

    var body: some View {
        Menu {
            ForEach(self.viewModel.filterGroups) { group in
                Section(group.title) {
                    ForEach(group.options) { option in
                        Button {
                            self.viewModel.applySearchFilter(option)
                        } label: {
                            if option.isSelected {
                                Label(option.label, systemImage: "checkmark")
                            } else {
                                Text(option.label)
                            }
                        }
                        .disabled(option.params == nil)
                    }
                }
            }
            if self.viewModel.hasSearchFilters {
                Divider()
                Button(String(localized: "Clear Filters")) {
                    self.viewModel.clearSearchFilters()
                }
            }
        } label: {
            Label(String(localized: "Filters"), systemImage: "line.3.horizontal.decrease")
                .labelStyle(.titleAndIcon)
                .font(.subheadline.weight(.medium))
                .padding(.horizontal, 12)
                .frame(height: 32)
        }
        .buttonStyle(.plain)
        .glassEffect(self.viewModel.hasSearchFilters ? .regular.tint(.accentColor).interactive() : .regular.interactive(), in: .capsule)
        .accessibilityAddTraits(self.viewModel.hasSearchFilters ? .isSelected : [])
    }
}

// MARK: - SearchField

/// The search field: what is typed, a button to clear it, and Search on the keyboard.
private struct SearchField: View {
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    let submit: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "Search YouTube"), text: self.$text)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(self.isFocused)
                .onSubmit(self.submit)
            if !self.text.isEmpty {
                Button {
                    self.text = ""
                    self.isFocused.wrappedValue = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear"))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
    }
}

// MARK: - ChannelResultRow

/// A channel among search results.
struct ChannelResultRow: View {
    @Environment(AppRouter.self) private var router

    let channel: YouTubeChannel

    var body: some View {
        Button {
            self.router.open(.channel(id: self.channel.channelId, name: self.channel.name))
        } label: {
            HStack(spacing: 14) {
                ChannelAvatar(url: self.channel.thumbnailURL, size: 56)
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.channel.name)
                        .font(.body.weight(.medium))
                    let details = [self.channel.handle, self.channel.subscriberCountText].compactMap(\.self).joined(separator: " · ")
                    if !details.isEmpty {
                        Text(details)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
    }
}

// MARK: - PlaylistRow

/// A playlist in a list: its cover beside its title, owner and size.
struct PlaylistRow: View {
    @Environment(AppRouter.self) private var router

    let playlist: YouTubePlaylist

    var body: some View {
        Button {
            self.router.open(.playlist(id: self.playlist.playlistId, title: self.playlist.title))
        } label: {
            HStack(alignment: .top, spacing: 12) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: self.playlist.thumbnailURL, targetSize: CGSize(width: 320, height: 180))
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "list.and.film")
                            .font(.caption.weight(.semibold))
                            .padding(5)
                            .foregroundStyle(.white)
                            .background(.black.opacity(0.75), in: .rect(cornerRadius: 5))
                            .padding(6)
                            .accessibilityHidden(true)
                    }
                    .clipShape(.rect(cornerRadius: 10))
                    .frame(width: 160)
                VStack(alignment: .leading, spacing: 3) {
                    Text(self.playlist.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    let details = [self.playlist.channelName, self.playlist.videoCountText].compactMap(\.self).joined(separator: " · ")
                    if !details.isEmpty {
                        Text(details)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
    }
}
