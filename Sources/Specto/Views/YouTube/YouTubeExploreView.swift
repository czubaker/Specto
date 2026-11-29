import SwiftUI

// MARK: - YouTubeExploreView

/// Explore surface: public destination feeds (Gaming, News, Sports, …) —
/// YouTube's successors to the retired Trending page.
struct YouTubeExploreView: View {
    @Bindable var viewModel: YouTubeExploreViewModel

    @State private var gridSettings = SettingsManager.shared

    /// View → Zoom In / Zoom Out scale the cards (YouTubeGridZoom).
    private var columns: [GridItem] {
        YouTubeGridZoom.columns(zoom: self.gridSettings.youtubeGridZoom)
    }

    var body: some View {
        VStack(spacing: 0) {
            ChipBar(
                String(localized: "Category"),
                selection: self.$viewModel.selectedDestination,
                options: YouTubeDestination.allCases
            ) { $0.displayName }
                .padding(.horizontal, DetailContentLayout.horizontalInset)
                .padding(.top, 16)
                .padding(.bottom, 12)
                .accessibilityIdentifier(AccessibilityID.YouTubeContent.exploreCategory)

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
                            await self.viewModel.refresh()
                        }
                    }
                case .loaded, .loadingMore:
                    if self.viewModel.videos.isEmpty {
                        ContentUnavailableView {
                            Label(String(localized: "Nothing here right now"), systemImage: "globe")
                        }
                    } else {
                        self.grid
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .navigationTitle(Text("Explore", comment: "YouTube explore title"))
        .task(id: self.viewModel.selectedDestination) {
            await self.viewModel.load()
        }
        .youtubePageRefreshable {
            await self.viewModel.refresh()
        }
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: self.columns, spacing: 20) {
                ForEach(self.viewModel.videos) { video in
                    NavigationLink(value: YouTubeRoute.watch(video)) {
                        VideoCard(video: video, thumbnailSize: YouTubeGridZoom.thumbnailSize(zoom: self.gridSettings.youtubeGridZoom))
                    }
                    .buttonStyle(.interactiveCard)
                    .youtubeVideoContextMenu(for: video)
                }
            }
            .padding(.vertical, 20)
            // Edge-to-edge with a resting inset so the grid extends under the
            // floating glass sidebar.
            .detailScrollContentInset()
        }
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let exploreCategory = "youtubeContent.exploreCategory"
}
