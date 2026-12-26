import SwiftUI

// MARK: - MusicPlaylistScreen

/// An album or a playlist of YouTube Music: its cover, Play and Shuffle, and its songs.
struct MusicPlaylistScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let playlistId: String
    let title: String?

    @State private var loader = Loader<PlaylistTracksResponse>()
    @State private var moreSongs: [Song] = []
    @State private var continuation: String?
    @State private var pagingFailed = false

    var body: some View {
        ScrollView {
            if let response = self.loader.value {
                self.content(response.detail)
            } else {
                PageStateView(state: self.loader.state, isEmpty: true) {
                    await self.reload()
                } empty: {
                    EmptyView()
                }
            }
        }
        .arrives(self.loader.value != nil)
        .navigationTitle(self.loader.value?.detail.title ?? self.title ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await self.loader.load {
                try await self.services.musicClient.getPlaylist(id: self.playlistId)
            }
            if self.continuation == nil, self.moreSongs.isEmpty {
                self.continuation = self.loader.value?.continuationToken
            }
        }
    }

    private func reload() async {
        self.moreSongs = []
        self.pagingFailed = false
        await self.loader.reload {
            try await self.services.musicClient.getPlaylist(id: self.playlistId)
        }
        self.continuation = self.loader.value?.continuationToken
    }

    private func content(_ detail: PlaylistDetail) -> some View {
        let songs = detail.tracks + self.moreSongs
        return LazyVStack(spacing: 18) {
            MusicHeader(
                title: detail.title,
                subtitle: [detail.author?.name, detail.duration].compactMap(\.self).joined(separator: " · "),
                imageURL: detail.thumbnailURL,
                songs: songs
            )
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    SongRow(song: song, number: detail.isAlbum ? index + 1 : nil) {
                        MusicPlayback.play(songs, at: index, player: self.player, auth: self.authService)
                    }
                }
                if let page = self.continuation {
                    PagingFooter(page: page, hasFailed: self.$pagingFailed) {
                        await self.loadMore()
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 12)
    }

    private func loadMore() async {
        guard let token = self.continuation else { return }
        do {
            let page = try await self.services.musicClient.getPlaylistContinuation(token: token)
            // The same page can come twice: the end of the list left the screen and came back
            // while YouTube answered.
            guard self.continuation == token else { return }
            self.moreSongs += page.tracks
            self.continuation = page.continuationToken == token ? nil : page.continuationToken
        } catch {
            // Cancelled when the end of the list left the screen (a page opened over it):
            // the songs after it are asked for again when it is back.
            guard self.continuation == token, !Task.isCancelled else { return }
            self.pagingFailed = true
        }
    }
}

// MARK: - MusicLikedSongsScreen

struct MusicLikedSongsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    @State private var loader = Loader<LikedSongsResponse>()
    @State private var moreSongs: [Song] = []
    @State private var continuation: String?
    @State private var pagingFailed = false

    var body: some View {
        ScrollView {
            if let songs = self.likedSongs {
                LazyVStack(spacing: 18) {
                    MusicHeader(title: String(localized: "Liked Music"), subtitle: "", imageURL: nil, songs: songs)
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                            SongRow(song: song) {
                                MusicPlayback.play(songs, at: index, player: self.player, auth: self.authService)
                            }
                        }
                        if let page = self.continuation {
                            PagingFooter(page: page, hasFailed: self.$pagingFailed) {
                                await self.loadMore()
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.vertical, 12)
            } else {
                PageStateView(state: self.loader.state, isEmpty: true) {
                    await self.loader.reload(self.fetch)
                    self.continuation = self.loader.value?.continuationToken
                } empty: {
                    EmptyView()
                }
            }
        }
        .arrives(self.loader.value != nil)
        // By the songs that left, not by those listed: a page that arrives isn't animated.
        .animation(.smooth(duration: 0.3), value: self.likedSongs.map { self.listedSongs.count - $0.count })
        .navigationTitle(String(localized: "Liked Music"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await self.loader.load(self.fetch)
            if self.continuation == nil, self.moreSongs.isEmpty {
                self.continuation = self.loader.value?.continuationToken
            }
        }
    }

    /// The list as YouTube Music has it, set against what was rated here while it was on its
    /// way (`SongLikeStatusManager`, as the Mac's Liked Music does): a song just unliked is
    /// left out, one just liked is put first, and the rest are known as liked from here on.
    private func fetch() async throws -> LikedSongsResponse {
        let likes = SongLikeStatusManager.shared
        let request = likes.beginLikedMusicRequest()
        defer { likes.finishLikedMusicRequest(request) }
        let response = try await self.services.musicClient.getLikedSongs()
        let songs = likes.reconcileLikedMusicTracks(response.songs, snapshot: request, deduplicating: true)?.tracks
        return LikedSongsResponse(songs: songs ?? response.songs, continuationToken: response.continuationToken)
    }

    /// The next page, set against the ratings as the first one is (`fetch`).
    private func loadMore() async {
        guard let token = self.continuation else { return }
        let likes = SongLikeStatusManager.shared
        let request = likes.beginLikedMusicRequest()
        defer { likes.finishLikedMusicRequest(request) }
        do {
            let page = try await self.services.musicClient.getPlaylistContinuation(token: token, requiresAuth: true)
            // The same page can come twice: the end of the list left the screen and came back
            // while YouTube answered.
            guard self.continuation == token else { return }
            // Nil once another account is on: the rest of this one's list is not its own.
            guard let reconciled = likes.reconcileLikedMusicTracks(page.tracks, snapshot: request, deduplicating: true) else {
                self.continuation = nil
                return
            }
            // A song liked just now is put into every page; it belongs to the top, not in here.
            var listed = Set(self.listedSongs.map(\.videoId)).union(reconciled.insertedVideoIDs)
            self.moreSongs += reconciled.tracks.filter { listed.insert($0.videoId).inserted }
            self.continuation = page.continuationToken == token ? nil : page.continuationToken
        } catch {
            // As a playlist's (`MusicPlaylistScreen`).
            guard self.continuation == token, !Task.isCancelled else { return }
            self.pagingFailed = true
        }
    }

    private var listedSongs: [Song] {
        (self.loader.value?.songs ?? []) + self.moreSongs
    }

    /// The songs that were listed, without those whose like was taken back since: a song
    /// leaves the list when it is unliked, as on the Mac.
    private var likedSongs: [Song]? {
        guard self.loader.value != nil else { return nil }
        let likes = SongLikeStatusManager.shared
        return self.listedSongs.filter { song in
            (likes.status(for: song.videoId) ?? .like) == .like
        }
    }
}

// MARK: - MusicHeader

/// The top of an album's or a playlist's page: the cover, the name, and Play and Shuffle.
private struct MusicHeader: View {
    let title: String
    let subtitle: String
    let imageURL: URL?
    let songs: [Song]

    var body: some View {
        VStack(spacing: 12) {
            if let imageURL = self.imageURL {
                RemoteImage(url: imageURL, targetSize: CGSize(width: 220, height: 220))
                    .frame(width: 220, height: 220)
                    .clipShape(.rect(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            }
            Text(self.title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            if !self.subtitle.isEmpty {
                Text(self.subtitle)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if !self.songs.isEmpty {
                MusicPlayButtons(songs: self.songs)
                    .padding(.top, 4)
                    .padding(.horizontal, MusicLayout.headerButtonOutset)
            }
        }
        .padding(.horizontal, MusicLayout.headerMargin)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }
}
