import SwiftUI

// MARK: - MusicArtistScreen

/// An artist on YouTube Music: Play, Shuffle, the artist's mix and Subscribe; the top songs; and
/// the artist's shelves in YouTube Music's order, each with "See all" where it has more.
struct MusicArtistScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let artistId: String
    let name: String?

    /// How many songs the page shows before "See all", as the Mac's does.
    private static let previewSongCount = 5

    @State private var loader = Loader<ArtistDetail>()
    /// What Subscribe was last set to here, until the page is read again.
    @State private var subscribedOverride: Bool?
    @State private var isSubscribing = false
    @State private var subscriptionError: String?
    /// Waiting for YouTube Music to name the mix's songs, or all of the artist's for a shuffle.
    @State private var isStartingMix = false
    @State private var isGatheringSongs = false
    @State private var showsWholeDescription = false

    var body: some View {
        ScrollView {
            if let detail = self.loader.value {
                self.content(detail)
            } else {
                PageStateView(state: self.loader.state, isEmpty: true) {
                    await self.reload()
                } empty: {
                    EmptyView()
                }
            }
        }
        .arrives(self.loader.value != nil)
        .navigationTitle(self.loader.value?.artist.name ?? self.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            await self.loader.load { try await self.services.musicClient.getArtist(id: self.artistId) }
        }
        .alert(
            String(localized: "Subscription Error"),
            isPresented: Binding(
                get: { self.subscriptionError != nil },
                set: { isPresented in
                    if !isPresented {
                        self.subscriptionError = nil
                    }
                }
            )
        ) {
            Button(String(localized: "OK")) {
                self.subscriptionError = nil
            }
        } message: {
            Text(self.subscriptionError ?? "")
        }
    }

    private func reload() async {
        self.subscribedOverride = nil
        await self.loader.reload { try await self.services.musicClient.getArtist(id: self.artistId) }
    }

    private func content(_ detail: ArtistDetail) -> some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            self.header(detail)
            if !detail.songs.isEmpty {
                self.topSongs(detail)
            }
            if !detail.episodes.isEmpty {
                let title = String(localized: "Latest episodes")
                MusicShelf(title: title, seeAll: self.seeAll(detail, .episodes, title: title)) {
                    ForEach(detail.episodes) { episode in
                        ArtistEpisodeCard(episode: episode)
                    }
                }
            }
            self.shelves(detail)
            if !detail.podcasts.isEmpty {
                let title = String(localized: "Podcasts")
                MusicShelf(title: title, seeAll: self.seeAll(detail, .podcasts, title: title)) {
                    ForEach(detail.podcasts) { show in
                        PodcastItemCard(item: .show(show))
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }

    // MARK: Header

    private func header(_ detail: ArtistDetail) -> some View {
        VStack(spacing: 12) {
            if let imageURL = detail.thumbnailURL ?? detail.artist.thumbnailURL {
                RemoteImage(url: imageURL, targetSize: CGSize(width: 200, height: 200))
                    .frame(width: 200, height: 200)
                    .clipShape(.circle)
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            }
            Text(detail.name)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            if let audience = detail.monthlyAudience ?? detail.artist.subtitle, !audience.isEmpty {
                Text(audience)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let description = detail.description, !description.isEmpty {
                // Three lines of it; a tap shows the rest, another folds it back.
                Button {
                    withAnimation(.smooth(duration: 0.3)) {
                        self.showsWholeDescription.toggle()
                    }
                } label: {
                    Text(description)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .lineLimit(self.showsWholeDescription ? nil : 3)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
            self.actions(detail)
                .padding(.top, 4)
                .padding(.horizontal, MusicLayout.headerButtonOutset)
        }
        .padding(.horizontal, MusicLayout.headerMargin)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
    }

    /// Two rows of buttons the same size: Play and Shuffle, then the mix and Subscribe, as far
    /// as the artist has them.
    private func actions(_ detail: ArtistDetail) -> some View {
        let showsSubscribe = detail.channelId != nil && self.authService.hasPersonalAccount
        return VStack(spacing: 12) {
            if !detail.songs.isEmpty {
                HStack(spacing: 12) {
                    Button {
                        MusicPlayback.play(detail.songs, at: 0, player: self.player, auth: self.authService)
                    } label: {
                        Label(String(localized: "Play"), systemImage: "play.fill")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glassProminent)
                    Button {
                        Task { await self.shuffleAll(detail) }
                    } label: {
                        Label(String(localized: "Shuffle"), systemImage: "shuffle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.glass)
                    .disabled(self.isGatheringSongs)
                }
            }
            if detail.mixPlaylistId != nil || showsSubscribe {
                HStack(spacing: 12) {
                    if let mixPlaylistId = detail.mixPlaylistId {
                        Button {
                            Task { await self.playMix(mixPlaylistId) }
                        } label: {
                            Label(String(localized: "Mix"), systemImage: "play.circle")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .disabled(self.isStartingMix)
                    }
                    if showsSubscribe {
                        self.subscribeButton(detail)
                    }
                }
            }
        }
        .font(.headline)
        .controlSize(.large)
    }

    private func subscribeButton(_ detail: ArtistDetail) -> some View {
        let isSubscribed = self.subscribedOverride ?? detail.isSubscribed
        return Button {
            Task { await self.toggleSubscription(detail) }
        } label: {
            Label(self.subscribeTitle(detail, isSubscribed: isSubscribed), systemImage: isSubscribed ? "checkmark" : "plus")
                .lineLimit(1)
                .minimumScaleFactor(0.75)
                .frame(maxWidth: .infinity)
                .contentTransition(.symbolEffect(.replace))
        }
        .buttonStyle(.glass)
        .disabled(self.isSubscribing)
        .animation(.snappy(duration: 0.25), value: isSubscribed)
    }

    /// YouTube Music's own words for the button, with how many have subscribed, as on the Mac.
    private func subscribeTitle(_ detail: ArtistDetail, isSubscribed: Bool) -> String {
        let title = isSubscribed
            ? detail.subscribedButtonText ?? String(localized: "Subscribed")
            : detail.unsubscribedButtonText ?? String(localized: "Subscribe")
        guard let count = detail.subscriberCount, !count.isEmpty else { return title }
        return "\(title) \(count)"
    }

    // MARK: Songs and shelves

    private func topSongs(_ detail: ArtistDetail) -> some View {
        let title = detail.songsSectionTitle ?? String(localized: "Top songs")
        let hasMore = detail.songs.count > Self.previewSongCount || detail.hasMoreSongs
        return VStack(alignment: .leading, spacing: 14) {
            MusicSectionTitle(title: title, seeAll: hasMore ? {
                self.router.open(.musicArtistSongs(TopSongsDestination(
                    artistId: detail.id,
                    artistName: detail.name,
                    title: title,
                    songs: detail.songs,
                    songsBrowseId: detail.songsBrowseId,
                    songsParams: detail.songsParams
                )))
            } : nil)
            ForEach(Array(detail.songs.prefix(Self.previewSongCount).enumerated()), id: \.offset) { index, song in
                SongRow(song: song) {
                    MusicPlayback.play(detail.songs, at: index, player: self.player, auth: self.authService)
                }
            }
        }
        .padding(.horizontal, 16)
    }

    /// The artist's shelves as YouTube Music orders them; for a page that names no order, the
    /// usual four.
    @ViewBuilder
    private func shelves(_ detail: ArtistDetail) -> some View {
        if detail.orderedSections.isEmpty {
            self.albumShelf(detail, detail.albums, title: String(localized: "Albums"), kind: .albums)
            self.albumShelf(detail, detail.singles, title: String(localized: "Singles & EPs"), kind: .singles)
            self.playlistShelf(detail, detail.playlistsByArtist, title: String(localized: "Playlists"))
            self.artistShelf(detail, detail.relatedArtists, title: String(localized: "Fans might also like"))
        } else {
            ForEach(detail.orderedSections) { section in
                switch section.content {
                case let .albums(albums):
                    self.albumShelf(detail, albums, title: section.title, kind: Self.albumShelfKind(for: section.title))
                case let .playlists(playlists):
                    self.playlistShelf(detail, playlists, title: section.title)
                case let .artists(artists):
                    self.artistShelf(detail, artists, title: section.title)
                }
            }
        }
    }

    @ViewBuilder
    private func albumShelf(_ detail: ArtistDetail, _ albums: [Album], title: String, kind: ArtistShelfKind) -> some View {
        if !albums.isEmpty {
            MusicShelf(title: title, seeAll: self.seeAll(detail, kind, title: title)) {
                ForEach(albums) { album in
                    MusicItemCard(item: .album(album))
                }
            }
        }
    }

    @ViewBuilder
    private func playlistShelf(_ detail: ArtistDetail, _ playlists: [Playlist], title: String) -> some View {
        if !playlists.isEmpty {
            MusicShelf(title: title, seeAll: self.seeAll(detail, .playlistsByArtist, title: title)) {
                ForEach(playlists) { playlist in
                    MusicItemCard(item: .playlist(playlist))
                }
            }
        }
    }

    @ViewBuilder
    private func artistShelf(_ detail: ArtistDetail, _ artists: [Artist], title: String) -> some View {
        if !artists.isEmpty {
            MusicShelf(title: title, seeAll: self.seeAll(detail, .relatedArtists, title: title)) {
                ForEach(artists) { artist in
                    MusicItemCard(item: .artist(artist))
                }
            }
        }
    }

    /// Which of the two album shelves a title names: the Mac's rule.
    private static func albumShelfKind(for title: String) -> ArtistShelfKind {
        let title = title.lowercased()
        return title.contains("single") || title.contains(" ep") || title.hasPrefix("ep") ? .singles : .albums
    }

    /// What "See all" on a shelf opens: a playlist's page, or the list YouTube Music keeps
    /// behind the shelf. Nothing where it keeps none, or keeps one the phone has no list for:
    /// only albums have the grid, and only episodes the list of episodes.
    private func seeAll(_ detail: ArtistDetail, _ kind: ArtistShelfKind, title: String) -> (() -> Void)? {
        guard let more = detail.moreEndpoints[kind] else { return nil }
        switch (more.pageType, kind) {
        case (.playlist, _):
            return {
                self.router.open(.musicPlaylist(id: more.browseId, title: title))
            }
        case (.discography, .albums), (.discography, .singles), (.artist, .episodes):
            return {
                self.router.open(.musicArtistSeeAll(ArtistSeeAllDestination(
                    artistName: detail.name,
                    sectionTitle: title,
                    endpoint: more
                )))
            }
        default:
            return nil
        }
    }

    // MARK: Actions

    /// Shuffles all of the artist's songs, not the few the page shows: they are asked for
    /// first. What the page has is shuffled if they do not come.
    private func shuffleAll(_ detail: ArtistDetail) async {
        guard !self.isGatheringSongs else { return }
        guard let browseId = detail.songsBrowseId else {
            MusicPlayback.shuffle(detail.songs, player: self.player, auth: self.authService)
            return
        }
        self.isGatheringSongs = true
        defer { self.isGatheringSongs = false }
        let intent = self.player.beginYouTubePlaybackIntent()
        let all = await (try? self.services.musicClient.getArtistSongs(browseId: browseId, params: detail.songsParams)) ?? []
        // Something else was started while the songs were on their way.
        guard self.player.youtubePlaybackIntentGeneration == intent else { return }
        MusicPlayback.shuffle(all.isEmpty ? detail.songs : all, player: self.player, auth: self.authService)
    }

    /// Plays the artist's mix: this artist and ones like them, as YouTube Music picks. In a new
    /// order every time, as on the Mac, since YouTube Music names the same songs for a while.
    private func playMix(_ playlistId: String) async {
        guard !self.isStartingMix else { return }
        self.isStartingMix = true
        defer { self.isStartingMix = false }
        let intent = self.player.beginYouTubePlaybackIntent()
        do {
            let mix = try await self.services.musicClient.getMixQueue(playlistId: playlistId, startVideoId: nil)
            guard self.player.youtubePlaybackIntentGeneration == intent else { return }
            guard !mix.songs.isEmpty else {
                self.reportMixFailure()
                return
            }
            MusicPlayback.shuffle(mix.songs, player: self.player, auth: self.authService)
        } catch is CancellationError {
            return
        } catch {
            self.reportMixFailure()
        }
    }

    private func reportMixFailure() {
        let name = String(localized: "Mix")
        YouTubeVideoActions.shared.showToast(message: String(localized: "Couldn't play “\(name)”."), isError: true)
    }

    private func toggleSubscription(_ detail: ArtistDetail) async {
        guard !self.isSubscribing, let channelId = detail.channelId else { return }
        self.isSubscribing = true
        defer { self.isSubscribing = false }
        let subscribe = !(self.subscribedOverride ?? detail.isSubscribed)
        do {
            if subscribe {
                try await self.services.musicClient.subscribeToArtist(channelId: channelId)
            } else {
                try await self.services.musicClient.unsubscribeFromArtist(channelId: channelId)
            }
            HapticService.toggle()
            self.subscribedOverride = subscribe
            MusicLibraryChanges.shared.note()
        } catch is CancellationError {
            return
        } catch {
            self.subscriptionError = error.localizedDescription
        }
    }
}

// MARK: - ArtistEpisodeCard

/// One of an artist's latest episodes on a shelf: a video of the artist's channel, often a
/// radio that is live. A tap plays it.
struct ArtistEpisodeCard: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let episode: ArtistEpisode

    private static let size = CGSize(width: 220, height: 124)

    var body: some View {
        Button {
            MusicPlayback.play([self.episode.playbackSong], at: 0, player: self.player, auth: self.authService)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                RemoteImage(url: self.episode.thumbnailURL, targetSize: Self.size)
                    .frame(width: Self.size.width, height: Self.size.height)
                    .clipShape(.rect(cornerRadius: 10))
                    .overlay(alignment: .topLeading) {
                        if self.episode.isLive {
                            LiveBadge()
                                .padding(8)
                        }
                    }
                Text(self.episode.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                if let subtitle = self.episode.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: Self.size.width, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - LiveBadge

/// The mark of something that is on the air now.
struct LiveBadge: View {
    var body: some View {
        Text(String(localized: "LIVE"))
            .font(.caption2.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 6)
            .padding(.vertical, 3)
            .background(.red, in: .rect(cornerRadius: 4))
    }
}

extension ArtistEpisode {
    /// The episode as the player takes it: a video with the episode's name and picture, as the
    /// Mac plays it.
    var playbackSong: Song {
        Song(id: self.videoId, title: self.title, artists: [], thumbnailURL: self.thumbnailURL, videoId: self.videoId)
    }
}
