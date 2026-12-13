import SwiftUI

// MARK: - MusicSearchKind

/// What a search of YouTube Music can be narrowed to: the Mac's own list, in its order.
enum MusicSearchKind: String, CaseIterable, Identifiable {
    case all
    case songs
    case videos
    case albums
    case artists
    case profiles
    case featuredPlaylists
    case communityPlaylists
    case podcasts
    case episodes

    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .all: String(localized: "All")
        case .songs: String(localized: "Songs")
        case .videos: String(localized: "Videos")
        case .albums: String(localized: "Albums")
        case .artists: String(localized: "Artists")
        case .profiles: String(localized: "Profiles")
        case .featuredPlaylists: String(localized: "Featured playlists")
        case .communityPlaylists: String(localized: "Community playlists")
        case .podcasts: String(localized: "Podcasts")
        case .episodes: String(localized: "Episodes")
        }
    }

    /// Asks YouTube Music for this kind alone, with the call the Mac's search makes for it.
    /// Everything at once is the mixed search: YouTube Music's own pick of each kind.
    func search(_ query: String, with client: any YTMusicClientProtocol) async throws -> SearchResponse {
        switch self {
        case .all: try await client.search(query: query)
        case .songs: try await client.searchSongsWithPagination(query: query)
        case .videos: try await client.searchVideos(query: query)
        case .albums: try await client.searchAlbums(query: query)
        case .artists: try await client.searchArtists(query: query)
        case .profiles: try await client.searchProfiles(query: query)
        case .featuredPlaylists: try await client.searchFeaturedPlaylists(query: query)
        case .communityPlaylists: try await client.searchCommunityPlaylists(query: query)
        case .podcasts: try await client.searchPodcasts(query: query)
        case .episodes: try await client.searchEpisodes(query: query)
        }
    }
}

// MARK: - MusicSearchScreen

/// Search of YouTube Music: a little of everything for what was typed, or one kind of result
/// alone, as long a list of it as YouTube Music has.
struct MusicSearchScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService
    @Environment(AppRouter.self) private var router

    @State private var query = ""
    @State private var searched = ""
    /// What the results are narrowed to. It stays for the next thing searched, as on the Mac.
    @State private var kind = MusicSearchKind.all
    @State private var loader = Loader<SearchResponse>()
    /// The pages of a narrowed search after its first, and YouTube Music's word for the next.
    @State private var laterItems: [SearchResultItem] = []
    @State private var continuation: String?
    @State private var pagingFailed = false
    /// Counts the searches, so that a page which arrives for an earlier one is dropped.
    @State private var searchCount = 0
    /// What YouTube Music offers to finish the typing with.
    @State private var suggestions: [SearchSuggestion] = []
    /// Where the results are scrolled to: back to their top for every new search and kind.
    @State private var position = ScrollPosition(edge: .top)
    @FocusState private var isFocused: Bool

    private var showsSuggestions: Bool {
        self.isFocused && !self.suggestions.isEmpty
    }

    /// The kinds stand under the field while results, or the wait for them, are on the screen.
    private var showsKinds: Bool {
        !self.searched.isEmpty && !self.showsSuggestions
    }

    var body: some View {
        ScrollView {
            if self.showsSuggestions {
                self.suggestionList
            } else if self.searched.isEmpty {
                ContentUnavailableView(
                    String(localized: "Search"),
                    systemImage: "magnifyingglass",
                    description: Text(String(localized: "Search songs, albums, artists..."))
                )
                .padding(.top, 60)
            } else if let results = self.loader.value {
                if self.kind == .all {
                    self.shelves(results)
                } else {
                    self.list(results)
                }
            } else {
                PageStateView(state: self.loader.state, isEmpty: true) {
                    await self.load()
                } empty: {
                    EmptyView()
                }
            }
        }
        .scrollPosition(self.$position)
        .arrives(!self.searched.isEmpty && self.loader.value != nil)
        .animation(.easeOut(duration: 0.2), value: self.showsSuggestions)
        .scrollDismissesKeyboard(.immediately)
        // A second tap on Search in the tab bar: straight to typing.
        .onChange(of: self.router.searchFocusRequests) {
            self.isFocused = true
        }
        .task(id: self.query) {
            await self.suggest()
        }
        // A bar, and not an inset: the list fades out under the whole of it, the gap between
        // the field and the kinds included, where rows used to show through.
        .safeAreaBar(edge: .top, spacing: 0) {
            VStack(spacing: 10) {
                self.field
                if self.showsKinds {
                    self.kinds
                        .transition(.opacity)
                }
            }
            .padding(.vertical, 8)
            .animation(.snappy(duration: 0.25), value: self.showsKinds)
        }
        .navigationTitle(String(localized: "Search"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ModeToolbarItem()
        }
    }

    // MARK: The field and the kinds

    private var field: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField(String(localized: "Search songs, albums, artists..."), text: self.$query)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .focused(self.$isFocused)
                .onSubmit {
                    Task { await self.submit() }
                }
            if !self.query.isEmpty {
                Button {
                    self.query = ""
                    self.isFocused = true
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(String(localized: "Clear"))
            }
        }
        .padding(.horizontal, 14)
        .frame(height: 44)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.horizontal, 16)
    }

    private var kinds: some View {
        GlassChoiceRow(label: String(localized: "Filter")) {
            ForEach(MusicSearchKind.allCases) { kind in
                GlassChoiceButton(title: kind.title, isPicked: kind == self.kind) {
                    Task { await self.pick(kind) }
                }
            }
        }
    }

    // MARK: Suggestions

    /// Asks for suggestions once the typing has paused, and not for what was just searched.
    private func suggest() async {
        let typed = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty, typed != self.searched else {
            self.suggestions = []
            return
        }
        try? await Task.sleep(for: .milliseconds(200))
        guard !Task.isCancelled else { return }
        let found = await (try? self.services.musicClient.getSearchSuggestions(query: typed)) ?? []
        // A search made while YouTube answered does not change the field, so it cancels nothing.
        guard !Task.isCancelled, typed != self.searched else { return }
        self.suggestions = found
    }

    private var suggestionList: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(self.suggestions) { suggestion in
                Button {
                    self.query = suggestion.query
                    Task { await self.submit() }
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "magnifyingglass")
                            .foregroundStyle(.secondary)
                            .accessibilityHidden(true)
                        Text(suggestion.query)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Image(systemName: "arrow.up.left")
                            .font(.footnote)
                            .foregroundStyle(.tertiary)
                            .accessibilityHidden(true)
                    }
                    .padding(.horizontal, 16)
                    .frame(minHeight: 44)
                    .contentShape(.rect)
                }
                .buttonStyle(.pressableRow)
            }
        }
        .padding(.vertical, 4)
        .transition(.opacity)
    }

    // MARK: Searching

    /// Searches for what is in the field.
    private func submit() async {
        let query = self.query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return }
        self.searched = query
        self.suggestions = []
        self.isFocused = false
        await self.load()
    }

    /// Narrows the results on the screen to one kind, or widens them back to everything.
    private func pick(_ kind: MusicSearchKind) async {
        guard kind != self.kind else { return }
        self.kind = kind
        await self.load()
    }

    /// Asks YouTube Music for what was searched, narrowed to the kind picked.
    private func load() async {
        let query = self.searched
        let kind = self.kind
        self.searchCount += 1
        self.laterItems = []
        self.continuation = nil
        self.pagingFailed = false
        // The list before this one may have been read far down: this one starts at its top.
        self.position.scrollTo(edge: .top)
        let loader = Loader<SearchResponse>()
        self.loader = loader
        await loader.load {
            try await kind.search(query, with: self.services.musicClient)
        }
        // Only a narrowed search goes on: the mixed one has no further pages, as on the Mac.
        guard loader === self.loader, kind != .all else { return }
        self.continuation = loader.value?.continuationToken
    }

    private func loadMore() async {
        guard let token = self.continuation else { return }
        let search = self.searchCount
        do {
            let page = try await self.services.musicClient.getSearchContinuation(token: token)
            // Dropped when something else has been searched since, and when the same page came
            // twice: the end of the list left the screen and came back while YouTube answered.
            guard search == self.searchCount, self.continuation == token else { return }
            var listed = Set((self.loader.value?.items ?? []).map(\.contentIdentity))
            listed.formUnion(self.laterItems.map(\.contentIdentity))
            let new = page.items.filter { listed.insert($0.contentIdentity).inserted }
            self.laterItems += new
            // A page with nothing new on it, or the same word again, is where the list ends.
            let next = page.continuationToken
            self.continuation = new.isEmpty || next == token ? nil : next
        } catch {
            // Cancelled when the end of the list left the screen: the page is asked for again
            // when it is back. Failed otherwise: the list keeps its place, and a button asks.
            guard search == self.searchCount, self.continuation == token, !Task.isCancelled else { return }
            self.pagingFailed = true
        }
    }

    // MARK: Results

    /// One kind of result alone, as a list that goes on as it is read to its end.
    private func list(_ results: SearchResponse) -> some View {
        let items = results.items + self.laterItems
        // What a tapped song plays on with: the list's songs and videos, in its order.
        let songs = items.compactMap { item -> Song? in
            switch item {
            case let .song(song), let .video(song): song
            default: nil
            }
        }
        return LazyVStack(alignment: .leading, spacing: 14) {
            if items.isEmpty {
                ContentUnavailableView.search(text: self.searched)
            }
            ForEach(Array(items.enumerated()), id: \.offset) { _, item in
                MusicSearchRow(item: item) { song in
                    let index = songs.firstIndex(of: song) ?? 0
                    MusicPlayback.play(songs, at: index, player: self.player, auth: self.authService)
                }
            }
            if self.continuation != nil {
                if self.pagingFailed {
                    Button(String(localized: "Load More")) {
                        // The spinner comes back, and asks.
                        self.pagingFailed = false
                    }
                    .buttonStyle(.glass)
                    .frame(maxWidth: .infinity)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .task(id: self.continuation) {
                            await self.loadMore()
                        }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// A little of everything: the songs as a list, the rest as shelves.
    @ViewBuilder
    private func shelves(_ results: SearchResponse) -> some View {
        let songs = results.songs + results.videos
        LazyVStack(alignment: .leading, spacing: 26) {
            if results.items.isEmpty {
                ContentUnavailableView.search(text: self.searched)
            }
            if !songs.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text(String(localized: "Songs"))
                        .font(.title3.weight(.semibold))
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        SongRow(song: song) {
                            MusicPlayback.play(songs, at: index, player: self.player, auth: self.authService)
                        }
                    }
                }
                .padding(.horizontal, 16)
            }
            if !results.artists.isEmpty {
                MusicShelf(title: String(localized: "Artists")) {
                    ForEach(results.artists) { artist in
                        MusicItemCard(item: .artist(artist))
                    }
                }
            }
            if !results.albums.isEmpty {
                MusicShelf(title: String(localized: "Albums")) {
                    ForEach(results.albums) { album in
                        MusicItemCard(item: .album(album))
                    }
                }
            }
            if !results.playlists.isEmpty {
                MusicShelf(title: String(localized: "Playlists")) {
                    ForEach(results.playlists) { playlist in
                        MusicItemCard(item: .playlist(playlist))
                    }
                }
            }
            if !results.podcastShows.isEmpty {
                MusicShelf(title: String(localized: "Podcasts")) {
                    ForEach(results.podcastShows) { show in
                        PodcastItemCard(item: .show(show))
                    }
                }
            }
            if !results.podcastEpisodes.isEmpty {
                MusicShelf(title: String(localized: "Episodes")) {
                    ForEach(results.podcastEpisodes) { episode in
                        PodcastItemCard(item: .episode(episode))
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }
}

// MARK: - MusicSearchRow

/// One result of a narrowed search. A song, a video or an episode plays; the rest opens a page.
private struct MusicSearchRow: View {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let item: SearchResultItem
    /// Plays a song of the list, and the list's other songs after it.
    let playSong: (Song) -> Void

    var body: some View {
        switch self.item {
        case let .song(song), let .video(song):
            SongRow(song: song) {
                self.playSong(song)
            }
        case let .album(album), let .audiobook(album):
            self.page {
                self.router.open(.musicPlaylist(id: album.id, title: album.title))
            }
            .contextMenu {
                AlbumMenuItems(album: album)
            }
        case let .artist(artist), let .profile(artist):
            self.page(isRound: true) {
                self.router.open(.musicArtist(id: artist.id, name: artist.name))
            }
            .contextMenu {
                ArtistMenuItems(artist: artist)
            }
        case let .playlist(playlist):
            self.page {
                self.router.open(.musicPlaylist(id: playlist.id, title: playlist.title))
            }
            .contextMenu {
                PlaylistMenuItems(playlist: playlist)
            }
        case let .podcastShow(show):
            self.page {
                self.router.open(.podcastShow(show))
            }
            .disabled(!show.hasNavigableId)
            .contextMenu {
                PodcastShowLinkItems(show: show)
            }
        case let .podcastEpisode(episode):
            let play = {
                MusicPlayback.play([episode.playbackSong], at: 0, player: self.player, auth: self.authService)
            }
            self.page(opensPage: false, action: play)
                .contextMenu {
                    PodcastEpisodeMenuItems(episode: episode, play: play)
                }
        }
    }

    /// The row of anything but a song, with the Mac's own words for whose it is.
    private func page(isRound: Bool = false, opensPage: Bool = true, action: @escaping () -> Void) -> MusicPageRow {
        MusicPageRow(
            title: self.item.title,
            subtitle: self.item.subtitle,
            imageURL: self.item.thumbnailURL,
            isRound: isRound,
            opensPage: opensPage,
            action: action
        )
    }
}

// MARK: - MusicPageRow

/// An album, an artist, a playlist or a show in a list: its cover (round for an artist), its
/// name and whose it is.
struct MusicPageRow: View {
    let title: String
    let subtitle: String?
    let imageURL: URL?
    var isRound = false
    /// A tap leads to a page, which the chevron says. An episode plays, and has none.
    var opensPage = true
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            HStack(spacing: 12) {
                RemoteImage(url: self.imageURL, targetSize: CGSize(width: 56, height: 56))
                    .frame(width: 56, height: 56)
                    .clipShape(self.isRound ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 8)))
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.title)
                        .font(.body)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let subtitle = self.subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if self.opensPage {
                    Image(systemName: "chevron.right")
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
    }
}
