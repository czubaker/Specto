import SwiftUI

// MARK: - WatchVideoList

/// Videos down the Watch's screen: a thumbnail over the title, one after another.
struct WatchVideoList: View {
    let videos: [YouTubeVideo]
    let state: LoadingState
    let emptyTitle: String
    var loadMore: (() async -> Void)?
    let retry: () async -> Void

    var body: some View {
        if self.videos.isEmpty {
            self.placeholder
        } else {
            List {
                ForEach(Array(self.videos.enumerated()), id: \.element.id) { index, video in
                    NavigationLink(value: WatchDestination.video(video)) {
                        WatchVideoCell(video: video)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 4, leading: 0, bottom: 8, trailing: 0))
                    .task {
                        if index >= self.videos.count - 3 {
                            await self.loadMore?()
                        }
                    }
                }
                if self.state == .loadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .listRowBackground(Color.clear)
                }
            }
            .listStyle(.plain)
        }
    }

    @ViewBuilder
    private var placeholder: some View {
        switch self.state {
        case .idle, .loading:
            ProgressView()
        case let .error(error):
            ScrollView {
                VStack(spacing: 8) {
                    Text(error.title)
                        .font(.headline)
                    Text(error.message)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                    if error.isRetryable {
                        Button(String(localized: "Try Again")) {
                            Task { await self.retry() }
                        }
                    }
                }
            }
        case .loaded, .loadingMore:
            ContentUnavailableView(self.emptyTitle, systemImage: "play.rectangle")
        }
    }
}

// MARK: - WatchVideoCell

struct WatchVideoCell: View {
    let video: YouTubeVideo

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Color.clear
                .aspectRatio(16 / 9, contentMode: .fit)
                .overlay {
                    RemoteImage(url: self.video.thumbnailURL, targetSize: CGSize(width: 200, height: 112))
                }
                .overlay(alignment: .bottomTrailing) {
                    if let length = self.video.isLive ? String(localized: "Live") : self.video.lengthText {
                        Text(length)
                            .font(.system(size: 11, weight: .semibold))
                            .monospacedDigit()
                            .padding(.horizontal, 4)
                            .padding(.vertical, 1)
                            .background(self.video.isLive ? AnyShapeStyle(.red) : AnyShapeStyle(.black.opacity(0.75)), in: .rect(cornerRadius: 4))
                            .padding(4)
                    }
                }
                .clipShape(.rect(cornerRadius: 10))
            Text(self.video.title)
                .font(.footnote.weight(.medium))
                .lineLimit(3)
            if let channel = self.video.channelName {
                Text(channel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - WatchSubscriptionsList

struct WatchSubscriptionsList: View {
    @Environment(WatchServices.self) private var services
    @State private var viewModel: YouTubeSubscriptionsViewModel?

    var body: some View {
        Group {
            if let viewModel = self.viewModel {
                WatchVideoList(
                    videos: viewModel.videos,
                    state: viewModel.loadingState,
                    emptyTitle: String(localized: "No subscription videos"),
                    loadMore: {
                        if viewModel.hasMoreVideos {
                            await viewModel.loadMore()
                        }
                    },
                    retry: { await viewModel.refresh() }
                )
            } else {
                ProgressView()
            }
        }
        .navigationTitle(String(localized: "Subscriptions"))
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubeSubscriptionsViewModel(client: self.services.youtubeClient)
            }
            await self.viewModel?.load()
        }
    }
}

// MARK: - WatchHomeList

struct WatchHomeList: View {
    @Environment(WatchServices.self) private var services
    @State private var viewModel: YouTubeHomeViewModel?

    var body: some View {
        Group {
            if let viewModel = self.viewModel {
                WatchVideoList(
                    videos: viewModel.videos,
                    state: viewModel.loadingState,
                    emptyTitle: String(localized: "Nothing to show"),
                    loadMore: {
                        if viewModel.hasMoreVideos {
                            await viewModel.loadMore()
                        }
                    },
                    retry: { await viewModel.refresh() }
                )
            } else {
                ProgressView()
            }
        }
        .navigationTitle(String(localized: "Home"))
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubeHomeViewModel(client: self.services.youtubeClient)
            }
            await self.viewModel?.load()
        }
    }
}

// MARK: - WatchHistoryList

struct WatchHistoryList: View {
    @Environment(WatchServices.self) private var services
    @State private var viewModel: YouTubeHistoryViewModel?

    var body: some View {
        Group {
            if let viewModel = self.viewModel {
                WatchVideoList(
                    videos: viewModel.videos,
                    state: viewModel.loadingState,
                    emptyTitle: String(localized: "No history"),
                    loadMore: {
                        if viewModel.hasMoreVideos {
                            await viewModel.loadMore()
                        }
                    },
                    retry: { await viewModel.refresh() }
                )
            } else {
                ProgressView()
            }
        }
        .navigationTitle(String(localized: "History"))
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubeHistoryViewModel(client: self.services.youtubeClient)
            }
            await self.viewModel?.load()
        }
    }
}

// MARK: - WatchPlaylistList

struct WatchPlaylistList: View {
    @Environment(WatchServices.self) private var services

    let playlistId: String
    let title: String

    @State private var viewModel: YouTubePlaylistViewModel?

    var body: some View {
        Group {
            if let viewModel = self.viewModel {
                WatchVideoList(
                    videos: viewModel.detail?.videos ?? [],
                    state: viewModel.loadingState,
                    emptyTitle: String(localized: "No videos"),
                    retry: { await viewModel.load() }
                )
            } else {
                ProgressView()
            }
        }
        .navigationTitle(self.title)
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubePlaylistViewModel(playlistId: self.playlistId, client: self.services.youtubeClient)
            }
            await self.viewModel?.load()
        }
    }
}

// MARK: - WatchSearchView

struct WatchSearchView: View {
    @Environment(WatchServices.self) private var services
    @State private var viewModel: YouTubeSearchViewModel?

    var body: some View {
        Group {
            if let viewModel = self.viewModel {
                WatchSearchResults(viewModel: viewModel)
            } else {
                ProgressView()
            }
        }
        .navigationTitle(String(localized: "Search"))
        .task {
            if self.viewModel == nil {
                let viewModel = YouTubeSearchViewModel(client: self.services.youtubeClient)
                self.viewModel = viewModel
                if let query = WatchDebugLaunch.searchQuery {
                    viewModel.query = query
                    await viewModel.search()
                }
            }
        }
    }
}

// MARK: - WatchSearchResults

private struct WatchSearchResults: View {
    @Bindable var viewModel: YouTubeSearchViewModel

    var body: some View {
        Group {
            if self.viewModel.query.isEmpty {
                List {
                    ForEach(self.viewModel.visibleRecentSearches, id: \.self) { entry in
                        Button(entry) {
                            Task { await self.viewModel.search(historyEntry: entry) }
                        }
                    }
                }
            } else {
                WatchVideoList(
                    videos: self.viewModel.results.videos,
                    state: self.viewModel.loadingState,
                    emptyTitle: String(localized: "No results found"),
                    loadMore: { await self.viewModel.loadMore() },
                    retry: { await self.viewModel.search() }
                )
            }
        }
        .searchable(text: self.$viewModel.query, prompt: Text(String(localized: "Search YouTube")))
        .onSubmit(of: .search) {
            Task { await self.viewModel.search() }
        }
    }
}
