import SwiftUI

/// View displaying the user's YouTube Music listening history.
/// Fetches history from the API and displays songs grouped by time period.
struct HistoryView: View {
    @State var viewModel: HistoryViewModel
    @Environment(PlayerService.self) private var playerService
    @Environment(AuthService.self) private var authService
    @State private var navigationPath = NavigationPath()
    @State private var networkMonitor = NetworkMonitor.shared
    @State private var isRefreshing = false
    @State private var isConfirmingClear = false

    var body: some View {
        NavigationStack(path: self.$navigationPath) {
            Group {
                // The Guest's history is on this Mac, so it stays readable offline.
                if !self.networkMonitor.isConnected, !self.authService.usesGuestLibrary {
                    ErrorView(
                        title: String(localized: "No Connection"),
                        message: String(localized: "Please check your internet connection and try again.")
                    ) {
                        Task { await self.performRefresh() }
                    }
                } else {
                    switch self.viewModel.loadingState {
                    case .idle, .loading:
                        LoadingView(String(localized: "Loading..."))
                    case .loaded, .loadingMore:
                        self.contentView
                    case let .error(error):
                        ErrorView(error: error) {
                            Task { await self.performRefresh() }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .localizedNavigationTitle("Listening History")
            .navigationDestinations(client: self.viewModel.client)
        }
        .playerBarMusicNavigation(path: self.$navigationPath)
        .task {
            if self.viewModel.loadingState == .idle {
                await self.viewModel.load()
                self.viewModel.syncObservedPlayback(videoId: self.playerService.currentTrack?.videoId)
            }
        }
        .onAppear {
            self.viewModel.schedulePlaybackRefreshIfNeeded(for: self.playerService.currentTrack?.videoId)
        }
        .onChange(of: self.playerService.currentTrack?.videoId) { _, newVideoId in
            self.viewModel.schedulePlaybackRefreshIfNeeded(for: newVideoId)
        }
        .musicPageRefreshable {
            await self.performRefresh()
        }
        .popsNavigationStackOnSidebarReselect(path: self.$navigationPath, for: .history)
        .navigationSwipeBack(path: self.$navigationPath)
    }

    /// Refreshes with visual feedback: spinning icon → data swap.
    @discardableResult
    private func performRefresh() async -> Bool {
        self.isRefreshing = true
        let changed = await self.viewModel.refresh()
        self.isRefreshing = false
        return changed
    }

    // MARK: - Content

    private var headerView: some View {
        HStack(spacing: 16) {
            ZStack {
                RoundedRectangle.rounded(CornerRadius.medium)
                    .fill(
                        LinearGradient(
                            colors: [.blue, .purple],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 80, height: 80)

                Image(systemName: "clock.arrow.circlepath")
                    .font(.system(size: 32))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "History"))
                    .font(.title2)
                    .fontWeight(.bold)

                let todayCount = self.viewModel.sections.first?.items.count ?? 0
                Text(String(localized: "\(todayCount) songs listened today"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            // The Guest's history is on this Mac, so the Guest clears it here;
            // a Google account's is managed on YouTube Music.
            if self.authService.usesGuestLibrary, !self.viewModel.sections.isEmpty {
                GuestClearHistoryButton(isConfirming: self.$isConfirmingClear) {
                    GuestLibrary.shared.clearHistory()
                    Task { await self.performRefresh() }
                }
            }

            // In the header rather than the toolbar, whose trailing end
            // belongs to the window (Search and the account menu).
            Button {
                Task { await self.performRefresh() }
            } label: {
                Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
                    .labelStyle(.iconOnly)
                    .rotationEffect(.degrees(self.isRefreshing ? 360 : 0))
                    .animation(
                        self.isRefreshing ? .linear(duration: 0.8).repeatForever(autoreverses: false) : .default,
                        value: self.isRefreshing
                    )
            }
            .compatGlassButton()
            .buttonBorderShape(.circle)
            .help(String(localized: "Refresh"))
            .disabled(self.isRefreshing)
        }
    }

    private var contentView: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                self.headerView
                    .padding(.horizontal, 24)
                    .padding(.bottom, 16)

                ForEach(self.viewModel.sections) { section in
                    Text(section.title)
                        .font(.title3)
                        .fontWeight(.semibold)
                        .padding(.horizontal, 24)
                        .padding(.top, 20)
                        .padding(.bottom, 8)

                    let songs = section.items.compactMap { item -> Song? in
                        if case let .song(song) = item {
                            return song
                        }
                        return nil
                    }

                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        self.songRow(song, allSongs: songs, index: index)
                            .id("\(section.id)-\(index)")
                        if index < songs.count - 1 {
                            Divider()
                                .padding(.leading, 72)
                        }
                    }
                }

                if self.viewModel.hasMoreSections || self.viewModel.loadingState == .loadingMore {
                    LoadMoreFooter(
                        isLoading: self.viewModel.loadingState == .loadingMore || self.viewModel.isRefreshingHistory,
                        title: "Load More History",
                        loadingTitle: "Loading more history...",
                        autoLoad: true,
                        autoLoadTrigger: self.viewModel.sections.count
                    ) {
                        await self.viewModel.loadMore()
                    }
                }
            }
            .padding(.vertical, 20)
        }
        .accessibilityIdentifier(AccessibilityID.History.scrollView)
    }

    // MARK: - Song Row

    private func songRow(_ song: Song, allSongs: [Song], index: Int) -> some View {
        HoverObservingRow { isHovered in
            Button {
                Task {
                    await self.playerService.playQueue(allSongs, startingAt: index)
                }
            } label: {
                HStack(spacing: 12) {
                    SongThumbnailView(song: song)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(song.title)
                                .font(.system(size: 14))
                                .lineLimit(1)
                            if song.isExplicit == true {
                                ExplicitBadge()
                            }
                        }

                        Text(song.artistsDisplay)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }

                    Spacer()

                    Text(song.durationDisplay)
                        .font(.system(size: 12))
                        .foregroundStyle(.secondary)

                    LikeButton(song: song, isRowHovered: isHovered)

                    Image(systemName: "play.circle")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 24)
                .padding(.vertical, 8)
                .contentShape(Rectangle())
            }
            .buttonStyle(.interactiveRow(cornerRadius: CornerRadius.medium, isHovered: isHovered))
        }
        .contextMenu {
            SongContextMenu(
                song: song,
                client: self.viewModel.client,
                play: { Task { await self.playerService.playQueue(allSongs, startingAt: index) } }
            )
            if self.authService.usesGuestLibrary {
                Divider()
                Button(role: .destructive) {
                    GuestLibrary.shared.removeHistoryEntries(videoId: song.videoId)
                    Task { await self.performRefresh() }
                } label: {
                    Label(String(localized: "Remove from History"), systemImage: "minus.circle")
                }
            }
        }
    }
}
