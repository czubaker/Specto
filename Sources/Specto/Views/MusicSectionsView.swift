import SwiftUI

// MARK: - MusicSectionsView

/// A YouTube Music page made of shelves alone: Explore, Charts, Moods & Genres or New Releases.
struct MusicSectionsView: View {
    @State var viewModel: MusicSectionsViewModel
    @Environment(PlayerService.self) private var playerService
    @State private var navigationPath = NavigationPath()
    @State private var networkMonitor = NetworkMonitor.shared

    private var page: MusicSectionsViewModel.Page {
        self.viewModel.page
    }

    var body: some View {
        NavigationStack(path: self.$navigationPath) {
            Group {
                if !self.networkMonitor.isConnected {
                    ErrorView(
                        title: String(localized: "No Connection"),
                        message: String(localized: "Please check your internet connection and try again.")
                    ) {
                        Task { await self.viewModel.refresh() }
                    }
                } else {
                    switch self.viewModel.loadingState {
                    case .idle, .loading:
                        LoadingView(self.page.loadingTitle)
                    case .loaded, .loadingMore:
                        self.contentView
                    case let .error(error):
                        ErrorView(error: error) {
                            Task { await self.viewModel.refresh() }
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .localizedNavigationTitle(self.page.navigationItem.rawValue)
            .navigationDestinations(client: self.viewModel.client)
        }
        .playerBarMusicNavigation(path: self.$navigationPath)
        .onAppear {
            if self.viewModel.loadingState == .idle {
                Task {
                    await self.viewModel.load()
                }
            }
        }
        .musicPageRefreshable {
            await self.viewModel.refresh()
        }
        .popsNavigationStackOnSidebarReselect(path: self.$navigationPath, for: self.page.navigationItem)
        .navigationSwipeBack(path: self.$navigationPath)
    }

    // MARK: - Views

    @ViewBuilder
    private var contentView: some View {
        if self.page == .moodsAndGenres, self.viewModel.sections.isEmpty {
            VStack(spacing: 16) {
                ContentUnavailableView(
                    "No Moods & Genres Available",
                    systemImage: "guitars",
                    description: Text(String(localized: "Content may not be available in your region."))
                )
                self.loadMoreFooter
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 32) {
                    ForEach(self.viewModel.sections) { section in
                        self.sectionView(section)
                    }

                    self.loadMoreFooter
                }
                // Edge-to-edge so shelves slide under the glass sidebar; resting
                // inset is restored per-shelf via contentInset.
                .padding(.vertical, 20)
            }
            .accessibilityIdentifier(AccessibilityID.Explore.scrollView, isEnabled: self.page == .explore)
        }
    }

    @ViewBuilder
    private var loadMoreFooter: some View {
        if self.viewModel.hasMoreSections || self.viewModel.loadingState == .loadingMore {
            LoadMoreFooter(
                isLoading: self.viewModel.loadingState == .loadingMore,
                title: "Load More",
                loadingTitle: "Loading more...",
                autoLoad: true,
                autoLoadTrigger: self.viewModel.sections.count
            ) {
                await self.viewModel.loadMore()
            }
        }
    }

    private func sectionView(_ section: HomeSection) -> some View {
        HomeItemShelfSection(
            accessibilityLabel: section.title,
            items: section.items,
            // A grid without a title is parsed as "Charts", and moods are not numbered.
            isChart: section.isChart && self.page != .moodsAndGenres,
            contentInset: DetailContentLayout.horizontalInset,
            action: { item, _ in
                self.open(item)
            },
            playlistPlayAction: { item in
                self.playlistPlayAction(for: item)
            },
            header: {
                Text(section.title)
                    .font(.title2)
                    .fontWeight(.semibold)
            },
            contextMenu: { item, _ in
                HomeSectionItemContextMenu(
                    item: item,
                    client: self.viewModel.client,
                    play: { self.open(item) },
                    navigate: { self.navigationPath.append($0) }
                )
            }
        )
    }

    // MARK: - Actions

    private func playlistPlayAction(for item: HomeSectionItem) -> (() -> Void)? {
        guard case let .playlist(playlist) = item,
              SongActionsHelper.canQuickPlayPlaylist(playlist)
        else {
            return nil
        }

        return {
            SongActionsHelper.playPlaylist(
                playlist,
                client: self.viewModel.client,
                playerService: self.playerService
            )
        }
    }

    private func open(_ item: HomeSectionItem) {
        switch item {
        case let .song(song):
            // Play the song and fetch similar songs (radio queue) in the background
            Task {
                await self.playerService.playWithRadio(song: song)
            }
        case let .playlist(playlist):
            self.navigationPath.append(playlist)
        case let .album(album):
            self.navigationPath.append(album.detailPlaylist())
        case let .artist(artist):
            self.navigationPath.append(artist)
        }
    }
}

// The names the main window opens the pages by.
typealias ExploreView = MusicSectionsView
typealias ChartsView = MusicSectionsView
typealias MoodsAndGenresView = MusicSectionsView
typealias NewReleasesView = MusicSectionsView

private extension MusicSectionsViewModel.Page {
    /// The page's row in the sidebar, whose name is also its title.
    var navigationItem: NavigationItem {
        switch self {
        case .explore: .explore
        case .charts: .charts
        case .moodsAndGenres: .moodsAndGenres
        case .newReleases: .newReleases
        }
    }

    var loadingTitle: String {
        switch self {
        case .explore: String(localized: "Loading explore content...")
        case .charts: String(localized: "Loading charts...")
        case .moodsAndGenres: String(localized: "Loading moods & genres...")
        case .newReleases: String(localized: "Loading new releases...")
        }
    }
}

#Preview {
    let authService = AuthService()
    let client = YTMusicClient(authService: authService, webKitManager: .shared)
    MusicSectionsView(viewModel: ChartsViewModel(client: client))
        .environment(PlayerService())
        .environment(authService)
}
