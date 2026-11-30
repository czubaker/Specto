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
        // The chips scroll with the grid, so a scroll view reaches up under
        // the toolbar as on the other pages: with fixed chips there, macOS
        // drew the toolbar's dividing line all the time.
        ScrollView {
            VStack(alignment: .leading, spacing: Self.chipGap) {
                ChipBar(
                    String(localized: "Category"),
                    selection: self.$viewModel.selectedDestination,
                    options: YouTubeDestination.allCases
                ) { $0.displayName }
                    .accessibilityIdentifier(AccessibilityID.YouTubeContent.exploreCategory)

                self.content
            }
            // The chips sit as far below the toolbar's buttons as above the
            // grid.
            .padding(.top, DetailContentLayout.topPadding(belowToolbarButtons: Self.chipGap))
            .padding(.bottom, 20)
            // Edge-to-edge with a resting inset so the grid extends under the
            // floating glass sidebar.
            .detailScrollContentInset()
        }
        .navigationTitle(Text("Explore", comment: "YouTube explore title"))
        .task(id: self.viewModel.selectedDestination) {
            await self.viewModel.load()
        }
        .youtubePageRefreshable {
            await self.viewModel.refresh()
        }
    }

    /// The gap above and below the chips.
    private static let chipGap: CGFloat = 20

    /// A message or the spinner fills the rest of the window's height.
    private static let placeholderHeight: CGFloat = 360

    @ViewBuilder
    private var content: some View {
        switch self.viewModel.loadingState {
        case .idle, .loading:
            LoadingView()
                .frame(maxWidth: .infinity, minHeight: Self.placeholderHeight)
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
            .frame(maxWidth: .infinity, minHeight: Self.placeholderHeight)
        case .loaded, .loadingMore:
            if self.viewModel.videos.isEmpty {
                ContentUnavailableView {
                    Label(String(localized: "Nothing here right now"), systemImage: "globe")
                }
                .frame(maxWidth: .infinity, minHeight: Self.placeholderHeight)
            } else {
                LazyVGrid(columns: self.columns, spacing: 20) {
                    ForEach(self.viewModel.videos) { video in
                        NavigationLink(value: YouTubeRoute.watch(video)) {
                            VideoCard(video: video, thumbnailSize: YouTubeGridZoom.thumbnailSize(zoom: self.gridSettings.youtubeGridZoom))
                        }
                        .buttonStyle(.interactiveCard)
                        .youtubeVideoContextMenu(for: video)
                    }
                }
            }
        }
    }
}

// MARK: - AccessibilityID Additions

extension AccessibilityID.YouTubeContent {
    static let exploreCategory = "youtubeContent.exploreCategory"
}
