import SwiftUI

// MARK: - SearchScreen

/// Search: videos, channels and playlists, with the searches made before while the field is empty.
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

    @Bindable var viewModel: YouTubeSearchViewModel

    @FocusState private var isFieldFocused: Bool

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 20) {
                if self.viewModel.query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
        // A bar, and not an inset: the results fade out under the whole of it.
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 8) {
                SearchField(text: self.$viewModel.query, isFocused: self.$isFieldFocused) {
                    self.isFieldFocused = false
                    Task { await self.viewModel.search() }
                }
                if !self.viewModel.results.isEmpty {
                    self.filterBar
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var filterBar: some View {
        Picker(String(localized: "Search"), selection: self.$viewModel.selectedFilter) {
            ForEach(YouTubeSearchFilter.allCases) { filter in
                Text(filter.displayName).tag(filter)
            }
        }
        .pickerStyle(.segmented)
        .onChange(of: self.viewModel.selectedFilter) {
            Task { await self.viewModel.search() }
        }
    }

    @ViewBuilder
    private var recentSearches: some View {
        let entries = self.viewModel.visibleRecentSearches
        if entries.isEmpty {
            ContentUnavailableView(
                String(localized: "Search YouTube"),
                systemImage: "magnifyingglass",
                description: Text(String(localized: "Find videos, channels, and playlists."))
            )
            .padding(.top, 60)
        } else {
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
    }

    @ViewBuilder
    private var results: some View {
        let response = self.viewModel.results
        if !response.channels.isEmpty {
            VStack(spacing: 0) {
                ForEach(response.channels) { channel in
                    ChannelResultRow(channel: channel)
                }
            }
        }
        if !response.playlists.isEmpty {
            VStack(spacing: 14) {
                ForEach(response.playlists) { playlist in
                    PlaylistRow(playlist: playlist)
                }
            }
            .padding(.horizontal, 16)
        }
        // Search's results don't zoom, as on the Mac.
        VideoGrid(videos: response.videos.forFeed, loadMore: {
            await self.viewModel.loadMore()
        }, zooms: false)
        LoadingMoreFooter(isLoading: self.viewModel.loadingState == .loadingMore)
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
