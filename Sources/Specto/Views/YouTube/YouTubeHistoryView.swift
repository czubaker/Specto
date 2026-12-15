import SwiftUI

// MARK: - YouTubeHistoryView

/// Watch history: a paged list of video rows.
struct YouTubeHistoryView: View {
    let viewModel: YouTubeHistoryViewModel

    @Environment(AuthService.self) private var authService
    @State private var isConfirmingClear = false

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
                        await self.viewModel.refresh()
                    }
                }
            case .loaded, .loadingMore:
                if self.viewModel.videos.isEmpty {
                    ContentUnavailableView {
                        Label(String(localized: "No history"), systemImage: "clock.arrow.circlepath")
                    } description: {
                        Text("Videos you watch appear here.", comment: "Empty YouTube history description")
                    }
                } else {
                    self.historyList
                }
            }
        }
        .navigationTitle(Text("History", comment: "YouTube history title"))
        // Keyed on the view-model identity so a cold-launch account swap (which
        // rebuilds the model) re-fires the load instead of leaving the fresh,
        // idle model stuck. See YouTubeHomeView for the full rationale.
        .task(id: ObjectIdentifier(self.viewModel)) {
            await self.viewModel.load()
        }
        .youtubePageRefreshable {
            await self.viewModel.refresh()
        }
    }

    @State private var gridSettings = SettingsManager.shared

    /// View → Zoom In / Zoom Out scale the cards (YouTubeGridZoom).
    private var columns: [GridItem] {
        YouTubeGridZoom.columns(zoom: self.gridSettings.youtubeGridZoom)
    }

    private var historyList: some View {
        ScrollView {
            // The Guest's history is on this Mac, so the Guest clears it here;
            // a Google account's is managed on YouTube.
            if self.authService.usesGuestLibrary {
                HStack {
                    Spacer()
                    GuestClearHistoryButton(isConfirming: self.$isConfirmingClear) {
                        GuestLibrary.shared.clearWatchHistory()
                        Task { await self.viewModel.refresh() }
                    }
                }
                .padding(.horizontal, DetailContentLayout.horizontalInset)
                .padding(.top, 12)
            }
            LazyVGrid(columns: self.columns, spacing: 20) {
                ForEach(self.viewModel.videos) { video in
                    NavigationLink(value: YouTubeRoute.watch(video)) {
                        VideoCard(video: video, thumbnailSize: YouTubeGridZoom.thumbnailSize(zoom: self.gridSettings.youtubeGridZoom))
                    }
                    .buttonStyle(.interactiveCard)
                    .youtubeVideoContextMenu(for: video, removal: self.guestRemoval(for: video))
                }

                if self.viewModel.hasMoreVideos {
                    ProgressView()
                        .controlSize(.small)
                        .task(id: self.viewModel.paginationTrigger) {
                            await self.viewModel.loadMore()
                        }
                }
            }
            .youtubeTabPageTitle(.history)
            .padding(.vertical, 20)
            // Edge-to-edge with a resting inset so the grid extends under the
            // floating glass sidebar.
            .detailScrollContentInset()
        }
    }

    /// "Remove from History" for the Guest, whose history is on this Mac.
    private func guestRemoval(for video: YouTubeVideo) -> YouTubeVideoRemoval? {
        guard self.authService.usesGuestLibrary else { return nil }
        return YouTubeVideoRemoval(title: String(localized: "Remove from History")) {
            GuestLibrary.shared.removeWatchEntries(videoId: video.videoId)
            Task { await self.viewModel.refresh() }
        }
    }
}

// MARK: - GuestClearHistoryButton

/// Clears the Guest's history after a confirmation. Music's and YouTube's
/// history pages both show it, only for the Guest (ADR-0069).
struct GuestClearHistoryButton: View {
    @Binding var isConfirming: Bool
    let clear: () -> Void

    var body: some View {
        Button {
            self.isConfirming = true
        } label: {
            Label(String(localized: "Clear History"), systemImage: "trash")
                .labelStyle(.iconOnly)
        }
        .compatGlassButton()
        .buttonBorderShape(.circle)
        .help(String(localized: "Clear History"))
        .tourAnchor(.guestHistory)
        .confirmationDialog(
            String(localized: "Clear the history kept on this Mac?"),
            isPresented: self.$isConfirming
        ) {
            Button(String(localized: "Clear History"), role: .destructive, action: self.clear)
            Button(String(localized: "Cancel"), role: .cancel) {}
        }
    }
}
