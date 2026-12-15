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

    /// The Mac's glass chips in a window with the Mac's player bar; the iPhone's and a narrow
    /// window's own otherwise.
    @ViewBuilder private var chips: some View {
        if PlayerBarPlace.shared.hasPlayerBar {
            GlassChoiceRow(label: String(localized: "Category")) {
                ForEach(YouTubeDestination.allCases) { destination in
                    ChoiceChip(title: destination.displayName, isPicked: destination == self.viewModel.selectedDestination) {
                        guard destination != self.viewModel.selectedDestination else { return }
                        self.viewModel.selectedDestination = destination
                    }
                }
            }
        } else {
            self.flatChips
        }
    }

    private var flatChips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(YouTubeDestination.allCases) { destination in
                    Chip(title: destination.displayName, isSelected: destination == self.viewModel.selectedDestination) {
                        guard destination != self.viewModel.selectedDestination else { return }
                        self.viewModel.selectedDestination = destination
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        // The chips reach to 44 points for the finger; the row keeps the height of what shows.
        .padding(.vertical, -Chip.reach)
        .accessibilityLabel(String(localized: "Category"))
    }
}
