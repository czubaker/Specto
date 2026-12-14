import SwiftUI

// MARK: - HistoryScreen

/// The account's watch history.
struct HistoryScreen: View {
    @Environment(AppServices.self) private var services

    @State private var viewModel: YouTubeHistoryViewModel?

    var body: some View {
        RefreshableScrollView {
            await self.viewModel?.refresh()
        } content: {
            if let viewModel = self.viewModel {
                LazyVStack(spacing: 20) {
                    if viewModel.videos.isEmpty {
                        PageStateView(state: viewModel.loadingState, isEmpty: true) {
                            await viewModel.refresh()
                        } empty: {
                            ContentUnavailableView(String(localized: "No history"), systemImage: "clock.arrow.circlepath")
                        }
                    } else {
                        VideoGrid(videos: viewModel.videos) {
                            if viewModel.hasMoreVideos {
                                await viewModel.loadMore()
                            }
                        }
                        LoadingMoreFooter(isLoading: viewModel.loadingState == .loadingMore)
                    }
                }
                .padding(.vertical, 12)
                .arrives(!viewModel.videos.isEmpty)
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

// MARK: - PlaylistsScreen

/// The account's playlists: a list, and in a window with the Mac's player bar the Mac's card grid,
/// which zooms as its video grids do.
struct PlaylistsScreen: View {
    @Environment(AppServices.self) private var services

    @State private var viewModel: YouTubePlaylistsViewModel?
    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var settings = SettingsManager.shared

    var body: some View {
        RefreshableScrollView {
            await self.viewModel?.refresh()
        } content: {
            if let viewModel = self.viewModel {
                LazyVStack(spacing: 14) {
                    if viewModel.playlists.isEmpty {
                        PageStateView(state: viewModel.loadingState, isEmpty: true) {
                            await viewModel.refresh()
                        } empty: {
                            ContentUnavailableView(
                                String(localized: "No playlists"),
                                systemImage: "list.and.film",
                                description: Text(String(localized: "Playlists you create or save appear here."))
                            )
                        }
                    } else if self.playerBarPlace.hasPlayerBar {
                        LazyVGrid(columns: YouTubeGridZoom.columns(zoom: self.settings.youtubeGridZoom), alignment: .leading, spacing: 24) {
                            ForEach(viewModel.playlists) { playlist in
                                PlaylistCard(playlist: playlist)
                            }
                        }
                        .iPadZoomingGrid()
                    } else {
                        ForEach(viewModel.playlists) { playlist in
                            PlaylistRow(playlist: playlist)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .arrives(!viewModel.playlists.isEmpty)
            }
        }
        .navigationTitle(String(localized: "Playlists"))
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubePlaylistsViewModel(client: self.services.youtubeClient)
            }
            await self.viewModel?.load()
        }
    }
}

// MARK: - PlaylistScreen

/// One playlist: its videos in order. In a window with the Mac's player bar it's the Mac's page:
/// a header with the title, owner, size and Save to Library, over the videos as a card grid that
/// zooms. Watch Later and Liked Videos, tabs of that window, have no header: the tab says it.
struct PlaylistScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    let playlistId: String
    let title: String?

    @State private var viewModel: YouTubePlaylistViewModel?
    /// Whether the account can take videos off this playlist: Watch Later and its own.
    @State private var canRemoveVideos = false
    @State private var playerBarPlace = PlayerBarPlace.shared
    @Environment(\.leavesTitleToTabBar) private var leavesTitleToTabBar

    private var hasMacPage: Bool {
        self.playerBarPlace.hasPlayerBar
    }

    /// Watch Later or Liked Videos, which the window's tabs name.
    private var isTabList: Bool {
        self.playlistId == "WL" || self.playlistId == "LL"
    }

    var body: some View {
        RefreshableScrollView {
            await self.viewModel?.load()
        } content: {
            if let viewModel = self.viewModel, self.hasMacPage {
                self.macPage(viewModel)
            } else if let viewModel = self.viewModel {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let detail = viewModel.detail, !detail.videos.isEmpty {
                        let details = [detail.playlist.channelName, detail.playlist.videoCountText].compactMap(\.self).joined(separator: " · ")
                        if !details.isEmpty {
                            Text(details)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                        ForEach(detail.videos) { video in
                            VideoRow(video: video, removal: self.removal(of: video, from: detail, in: viewModel))
                        }
                    } else {
                        PageStateView(state: viewModel.loadingState, isEmpty: true) {
                            await viewModel.load()
                        } empty: {
                            ContentUnavailableView(String(localized: "No videos"), systemImage: "list.and.film")
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .arrives(viewModel.detail?.videos.isEmpty == false)
                // A video taken off the list makes room in a move.
                .animation(.smooth(duration: 0.3), value: viewModel.detail?.videos.count)
            }
        }
        .task(id: self.viewModel?.detail?.videos.first?.videoId) {
            // The Save dialog says which playlists are the account's, and it needs an account.
            guard self.authService.hasPersonalAccount, let sample = self.viewModel?.detail?.videos.first else {
                self.canRemoveVideos = false
                return
            }
            self.canRemoveVideos = await YouTubeVideoActions.shared.canEditPlaylist(self.playlistId, sampleVideo: sample)
        }
        // Unchecking this playlist in a video's Add to Playlist takes the video off it too.
        .onChange(of: YouTubeVideoActions.shared.lastPlaylistRemoval) { _, removal in
            guard let removal, removal.playlistId == self.playlistId else { return }
            self.viewModel?.dropVideo(id: removal.videoId)
        }
        .navigationTitle(self.viewModel?.detail?.playlist.title ?? self.title ?? String(localized: "Playlist"))
        .navigationBarTitleDisplayMode(.inline)
        // The Mac's header names the playlist in a wide window, and the bottom tab bar names
        // Watch Later or Liked Videos as a tab's first page.
        .toolbar(removing: (self.hasMacPage && !self.isTabList) || self.leavesTitleToTabBar ? .title : nil)
        .toolbar {
            if !self.hasMacPage, self.authService.hasPersonalAccount, let viewModel = self.viewModel,
               let isSaved = viewModel.detail?.isSavedToLibrary
            {
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        Task { await viewModel.toggleSaved() }
                    } label: {
                        Label(
                            isSaved ? String(localized: "Saved") : String(localized: "Save to Library"),
                            systemImage: isSaved ? "bookmark.fill" : "bookmark"
                        )
                    }
                    .disabled(viewModel.isSaveInFlight)
                }
            }
        }
        .task {
            if self.viewModel == nil {
                self.viewModel = YouTubePlaylistViewModel(playlistId: self.playlistId, client: self.services.youtubeClient)
            }
            // Coming back from a video keeps what is loaded.
            if self.viewModel?.detail == nil {
                await self.viewModel?.load()
            }
        }
    }

    // MARK: The Mac's page

    private func macPage(_ viewModel: YouTubePlaylistViewModel) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            if let detail = viewModel.detail, !self.isTabList {
                self.header(detail, viewModel: viewModel)
                    .padding(.horizontal, 16)
            }
            if let detail = viewModel.detail, !detail.videos.isEmpty {
                VideoGrid(videos: detail.videos, removal: { video in
                    self.removal(of: video, from: detail, in: viewModel)
                })
            } else {
                PageStateView(state: viewModel.loadingState, isEmpty: true) {
                    await viewModel.load()
                } empty: {
                    ContentUnavailableView(String(localized: "No videos"), systemImage: "list.and.film")
                }
            }
        }
        .padding(.vertical, 12)
        .arrives(viewModel.detail?.videos.isEmpty == false)
        .animation(.smooth(duration: 0.3), value: viewModel.detail?.videos.count)
    }

    /// The Mac's header (`YouTubePlaylistDetailView.header`): the title, owner and size, and
    /// Save to Library for a playlist the account can save.
    private func header(_ detail: YouTubePlaylistDetail, viewModel: YouTubePlaylistViewModel) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(detail.playlist.title)
                .font(.title.bold())
                .lineLimit(2)
            let meta = [detail.playlist.channelName, detail.playlist.videoCountText].compactMap(\.self)
            if !meta.isEmpty {
                Text(meta.joined(separator: " · "))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if self.authService.hasPersonalAccount, let isSaved = detail.isSavedToLibrary {
                Button {
                    Task { await viewModel.toggleSaved() }
                } label: {
                    Label(
                        isSaved ? String(localized: "Saved") : String(localized: "Save to Library"),
                        systemImage: isSaved ? "checkmark" : "plus"
                    )
                }
                .buttonStyle(.glass)
                .disabled(viewModel.isSaveInFlight)
                .padding(.top, 6)
            }
        }
    }

    /// Remove from Watch Later, or Remove from Playlist, on a playlist the account can edit.
    private func removal(
        of video: YouTubeVideo,
        from detail: YouTubePlaylistDetail,
        in viewModel: YouTubePlaylistViewModel
    ) -> VideoRemoval? {
        guard self.canRemoveVideos else { return nil }
        let isWatchLater = self.playlistId == "WL"
        let playlistTitle = isWatchLater ? String(localized: "Watch Later") : detail.playlist.title
        return VideoRemoval(
            title: isWatchLater ? String(localized: "Remove from Watch Later") : String(localized: "Remove from Playlist")
        ) {
            Task {
                await viewModel.removeVideo(video) { video in
                    await YouTubeVideoActions.shared.removeFromPlaylist(
                        video,
                        playlistId: self.playlistId,
                        title: playlistTitle
                    )
                }
            }
        }
    }
}

// MARK: - PlaylistCard

/// A playlist in a grid, as the Mac's cards show one (`YouTubePlaylistCard`): its cover with the
/// number of videos on it, over its title and owner.
struct PlaylistCard: View {
    @Environment(AppRouter.self) private var router

    let playlist: YouTubePlaylist

    var body: some View {
        Button {
            self.router.open(.playlist(id: self.playlist.playlistId, title: self.playlist.title))
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                Color.clear
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .overlay {
                        RemoteImage(url: self.playlist.thumbnailURL, targetSize: CGSize(width: 480, height: 270))
                    }
                    .overlay(alignment: .bottomTrailing) {
                        Group {
                            if let count = self.playlist.videoCountText {
                                Label(count, systemImage: "list.and.film")
                                    .labelStyle(.titleAndIcon)
                            } else {
                                Image(systemName: "list.and.film")
                            }
                        }
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .foregroundStyle(.white)
                        .background(.black.opacity(0.75), in: .rect(cornerRadius: 5))
                        .padding(6)
                    }
                    .clipShape(.rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    Text(self.playlist.title)
                        .font(.body.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let channelName = self.playlist.channelName {
                        Text(channelName)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 2)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }
}
