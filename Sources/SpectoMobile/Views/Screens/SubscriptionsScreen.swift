import SwiftUI

// MARK: - SubscriptionsScreen

/// Subscriptions: the channels the account follows, and their newest videos.
struct SubscriptionsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    @State private var viewModel: YouTubeSubscriptionsViewModel?

    var body: some View {
        RefreshableScrollView {
            await self.viewModel?.refresh()
        } content: {
            if !self.authService.hasPersonalAccount {
                SignInPrompt(message: String(localized: "Videos from channels you subscribe to appear here."))
            } else if let viewModel = self.viewModel {
                SubscriptionsContent(viewModel: viewModel)
            }
        }
        .navigationTitle(String(localized: "Subscriptions"))
        .toolbar {
            ModeToolbarItem()
            NotificationsToolbarItem()
            AccountToolbarItem()
        }
        .task(id: self.authService.hasPersonalAccount) {
            guard self.authService.hasPersonalAccount else { return }
            if self.viewModel == nil {
                self.viewModel = YouTubeSubscriptionsViewModel(client: self.services.youtubeClient)
            }
            await self.viewModel?.load()
        }
    }
}

// MARK: - SubscriptionsContent

private struct SubscriptionsContent: View {
    @Environment(AppRouter.self) private var router

    let viewModel: YouTubeSubscriptionsViewModel

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 20) {
            if !self.viewModel.channels.isEmpty {
                self.channelStrip
            }
            if self.viewModel.videos.isEmpty {
                PageStateView(state: self.viewModel.loadingState, isEmpty: true) {
                    await self.viewModel.refresh()
                } empty: {
                    ContentUnavailableView(
                        String(localized: "No subscription videos"),
                        systemImage: "play.square.stack",
                        description: Text(String(localized: "Videos from channels you subscribe to appear here."))
                    )
                }
            } else {
                VideoGrid(videos: self.viewModel.videos.forFeed) {
                    if self.viewModel.hasMoreVideos {
                        await self.viewModel.loadMore()
                    }
                }
                LoadingMoreFooter(isLoading: self.viewModel.loadingState == .loadingMore)
            }
        }
        .padding(.vertical, 12)
        .arrives(!self.viewModel.videos.isEmpty)
    }

    private var channelStrip: some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 14) {
                ForEach(self.viewModel.channels) { channel in
                    Button {
                        self.router.open(.channel(id: channel.channelId, name: channel.name))
                    } label: {
                        VStack(spacing: 6) {
                            ChannelAvatar(url: channel.thumbnailURL, size: 60)
                            Text(channel.name)
                                .font(.caption)
                                .lineLimit(1)
                                .frame(width: 72)
                        }
                    }
                    .buttonStyle(.pressable)
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - ChannelAvatar

/// A channel's round picture.
struct ChannelAvatar: View {
    let url: URL?
    let size: CGFloat

    var body: some View {
        RemoteImage(url: self.url, targetSize: CGSize(width: self.size, height: self.size))
            .frame(width: self.size, height: self.size)
            .clipShape(.circle)
    }
}
