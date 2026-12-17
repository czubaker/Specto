import SwiftUI

// MARK: - ExploreScreen

/// Explore: YouTube's pages for gaming, news, sports, live, fashion and learning, a chip for
/// each. They are the same for everyone, so they show signed out as well.
struct ExploreScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    /// Whether this is a tab's first screen rather than a page pushed from You.
    var isTab = false

    @State private var viewModel: YouTubeExploreViewModel?

    var body: some View {
        RefreshableScrollView {
            guard !self.authService.state.isInitializing else { return }
            await self.viewModel?.refresh()
        } content: {
            if let viewModel = self.viewModel {
                ExploreContent(viewModel: viewModel)
            }
        }
        .navigationTitle(String(localized: "Explore"))
        .toolbar {
            if self.isTab {
                ModeToolbarItem()
                NotificationsToolbarItem()
                AccountToolbarItem()
            }
        }
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubeExploreViewModel(client: self.services.youtubeClient)
            }
        }
        // Loads once there is a model, and again for another category. The model is made above
        // and not here: made here, it would change this task's own identity under it.
        .task(id: ExploreLoad(destination: self.viewModel?.selectedDestination, waits: self.authService.state.isInitializing)) {
            // Asked before the saved sign-in has been read, YouTube answers as to a stranger.
            guard !self.authService.state.isInitializing else { return }
            await self.viewModel?.load()
        }
    }
}

// MARK: - ExploreLoad

/// What a load of Explore depends on: the category, and whether the sign-in is still being read.
private struct ExploreLoad: Hashable {
    let destination: YouTubeDestination?
    let waits: Bool
}

// MARK: - ExploreContent

private struct ExploreContent: View {
    @Bindable var viewModel: YouTubeExploreViewModel

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            self.chips
            if self.viewModel.videos.isEmpty {
                PageStateView(state: self.viewModel.loadingState, isEmpty: true) {
                    await self.viewModel.refresh()
                } empty: {
                    ContentUnavailableView(String(localized: "Nothing here right now"), systemImage: "globe")
                }
            } else {
                VideoGrid(videos: self.viewModel.videos.forFeed)
                    .transition(.opacity)
            }
        }
        .padding(.vertical, 12)
        .animation(.smooth(duration: 0.25), value: self.viewModel.videos.isEmpty)
    }

    /// The categories as the Mac's glass chips (`ChipBar`), at a finger's size. Picking the one
    /// in use does nothing, as before; the one picked is kept in view.
    private var chips: some View {
        ChipBar(
            String(localized: "Category"),
            selection: Binding(
                get: { self.viewModel.selectedDestination },
                set: { self.viewModel.selectedDestination = $0 }
            ),
            options: YouTubeDestination.allCases
        ) { $0.displayName }
            // The chips scroll to the screen's edges, and rest at the page's inset.
            .safeAreaPadding(.horizontal, PageInset.side)
            // The bar keeps room for the glass's shadow; the row keeps the height of the chips.
            .padding(.vertical, -6)
    }
}
