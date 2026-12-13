import SwiftUI

// MARK: - MusicArtistSongsScreen

/// All of an artist's songs: what "See all" over the artist's top songs opens. The songs the
/// artist's page had are on screen at once; the rest replace them when YouTube Music names them.
struct MusicArtistSongsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let destination: TopSongsDestination

    @State private var allSongs: [Song]?
    @State private var isLoading = false

    private var songs: [Song] {
        self.allSongs ?? self.destination.songs
    }

    var body: some View {
        let songs = self.songs
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 14) {
                if !songs.isEmpty {
                    MusicPlayButtons(songs: songs)
                        .padding(.bottom, 6)
                        .frame(maxWidth: 520)
                        .frame(maxWidth: .infinity)
                }
                ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                    SongRow(song: song) {
                        MusicPlayback.play(songs, at: index, player: self.player, auth: self.authService)
                    }
                }
                if self.isLoading {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .transition(.opacity)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .animation(.smooth(duration: 0.3), value: self.isLoading)
        }
        .navigationTitle(self.destination.title)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await self.load()
        }
    }

    /// Asks for the whole list once. What the artist's page had stays if it does not come.
    private func load() async {
        guard self.allSongs == nil, !self.isLoading, let browseId = self.destination.songsBrowseId else { return }
        self.isLoading = true
        defer { self.isLoading = false }
        let all = try? await self.services.musicClient.getArtistSongs(browseId: browseId, params: self.destination.songsParams)
        guard let all, !all.isEmpty else { return }
        self.allSongs = all
    }
}

// MARK: - MusicArtistSeeAllScreen

/// The whole of one of an artist's shelves, behind its "See all": every album, or every
/// episode, whichever YouTube Music keeps there.
struct MusicArtistSeeAllScreen: View {
    let destination: ArtistSeeAllDestination

    var body: some View {
        switch self.destination.endpoint.pageType {
        case .discography:
            MusicArtistAlbumsScreen(destination: self.destination)
        case .artist:
            MusicArtistEpisodesScreen(destination: self.destination)
        case .playlist:
            // A playlist has its own page, and the artist's page opens that one.
            MusicPlaylistScreen(playlistId: self.destination.endpoint.browseId, title: self.destination.sectionTitle)
        }
    }
}

// MARK: - MusicArtistAlbumsScreen

/// Every album, single and EP of an artist, as a grid of covers.
private struct MusicArtistAlbumsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router

    let destination: ArtistSeeAllDestination

    @State private var loader = Loader<[Album]>()
    @State private var width: CGFloat = 0

    private static let inset: CGFloat = 16
    private static let gap: CGFloat = 16

    var body: some View {
        ScrollView {
            if let albums = self.loader.value, !albums.isEmpty {
                self.grid(albums)
            } else {
                PageStateView(state: self.loader.state, isEmpty: self.loader.value?.isEmpty ?? true) {
                    await self.loader.reload(self.fetch)
                } empty: {
                    ContentUnavailableView(String(localized: "Nothing to show"), systemImage: "square.stack")
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            self.width = width
        }
        .arrives(self.loader.value != nil)
        .navigationTitle(self.destination.sectionTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await self.loader.load(self.fetch)
        }
    }

    private func fetch() async throws -> [Album] {
        try await self.services.musicClient.getArtistDiscography(
            browseId: self.destination.endpoint.browseId,
            params: self.destination.endpoint.params
        )
    }

    /// Covers from edge to edge with the same gap everywhere: two across on an iPhone, more
    /// where there is room.
    private func grid(_ albums: [Album]) -> some View {
        let room = max(self.width - 2 * Self.inset, 0)
        let count = max(Int((room + Self.gap) / (170 + Self.gap)), 2)
        let size = max((room - CGFloat(count - 1) * Self.gap) / CGFloat(count), 100)
        let columns = Array(repeating: GridItem(.fixed(size), spacing: Self.gap, alignment: .top), count: count)
        return LazyVGrid(columns: columns, alignment: .leading, spacing: 20) {
            ForEach(albums) { album in
                MusicCard(title: album.title, subtitle: album.artistsDisplay, imageURL: album.thumbnailURL, size: size) {
                    self.router.open(.musicPlaylist(id: album.id, title: album.title))
                }
                .contextMenu {
                    AlbumMenuItems(album: album)
                }
            }
        }
        .padding(.horizontal, Self.inset)
        .padding(.vertical, 12)
    }
}

// MARK: - MusicArtistEpisodesScreen

/// Every one of an artist's latest episodes, as a list.
private struct MusicArtistEpisodesScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let destination: ArtistSeeAllDestination

    @State private var loader = Loader<[ArtistEpisode]>()

    var body: some View {
        ScrollView {
            if let episodes = self.loader.value, !episodes.isEmpty {
                LazyVStack(alignment: .leading, spacing: 16) {
                    ForEach(episodes) { episode in
                        self.row(episode)
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            } else {
                PageStateView(state: self.loader.state, isEmpty: self.loader.value?.isEmpty ?? true) {
                    await self.loader.reload(self.fetch)
                } empty: {
                    ContentUnavailableView(String(localized: "Nothing to show"), systemImage: "play.rectangle")
                }
            }
        }
        .arrives(self.loader.value != nil)
        .navigationTitle(self.destination.sectionTitle)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await self.loader.load(self.fetch)
        }
    }

    private func fetch() async throws -> [ArtistEpisode] {
        try await self.services.musicClient.getArtistEpisodesList(
            browseId: self.destination.endpoint.browseId,
            params: self.destination.endpoint.params
        )
    }

    private func row(_ episode: ArtistEpisode) -> some View {
        Button {
            MusicPlayback.play([episode.playbackSong], at: 0, player: self.player, auth: self.authService)
        } label: {
            HStack(alignment: .top, spacing: 12) {
                RemoteImage(url: episode.thumbnailURL, targetSize: CGSize(width: 142, height: 80))
                    .frame(width: 142, height: 80)
                    .clipShape(.rect(cornerRadius: 8))
                    .overlay(alignment: .topLeading) {
                        if episode.isLive {
                            LiveBadge()
                                .padding(6)
                        }
                    }
                VStack(alignment: .leading, spacing: 3) {
                    Text(episode.title)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let subtitle = episode.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    if let description = episode.description, !description.isEmpty {
                        Text(description)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
    }
}
