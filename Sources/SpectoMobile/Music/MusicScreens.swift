import SwiftUI

// MARK: - MusicHomeScreen

/// YouTube Music's home: its shelves of songs, albums, playlists and artists.
struct MusicHomeScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    @State private var loader = Loader<[HomeSection]>()
    /// The shelves after the first ones, loaded as the page is read to its end.
    @State private var moreSections: [HomeSection] = []
    @State private var hasMore = false
    @State private var isLoadingMore = false
    /// Counts the times the page was loaded anew, so shelves asked for before that are not
    /// added to it.
    @State private var generation = 0

    var body: some View {
        RefreshableScrollView {
            await self.reload()
        } content: {
            let sections = (self.loader.value ?? []) + self.moreSections
            LazyVStack(alignment: .leading, spacing: 28) {
                if sections.isEmpty {
                    PageStateView(state: self.loader.state, isEmpty: true) {
                        await self.reload()
                    } empty: {
                        ContentUnavailableView(String(localized: "Nothing to show"), systemImage: "music.note")
                    }
                } else {
                    MusicBrowseLinks()
                }
                ForEach(sections) { section in
                    MusicSectionShelf(section: section)
                }
                if self.hasMore, !sections.isEmpty {
                    // The end of the page asks for more of it when it comes into sight. On an
                    // iPad the first shelves don't fill the screen: there it asks at once, and
                    // again after each answer for as long as it is still in sight.
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .task(id: sections.count) {
                            await self.loadMore()
                        }
                }
            }
            .padding(.vertical, 12)
            .arrives(!sections.isEmpty)
        }
        .navigationTitle(String(localized: "Music"))
        .toolbar {
            ModeToolbarItem()
            AccountToolbarItem()
        }
        .task(id: self.authService.state.isInitializing) {
            // Asked before the saved sign-in has been read, the home is a stranger's, and it
            // stayed: nothing asks again once there is one (`HomeScreen` has the same wait).
            guard !self.authService.state.isInitializing else { return }
            await self.loader.load {
                try await self.services.musicClient.getHome(forceRefresh: false).sections
            }
            self.hasMore = self.services.musicClient.hasMoreHomeSections
        }
    }

    private func reload() async {
        guard !self.authService.state.isInitializing else { return }
        self.generation += 1
        await self.loader.reload {
            try await self.services.musicClient.getHome(forceRefresh: true).sections
        }
        // The client counts its pages from the start again.
        self.moreSections = []
        self.hasMore = self.services.musicClient.hasMoreHomeSections
    }

    /// Loads the shelves after the ones on the page.
    private func loadMore() async {
        guard self.hasMore, !self.isLoadingMore else { return }
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        let client = self.services.musicClient
        let generation = self.generation
        do {
            // An answer without a new shelf leaves the end of the page where it is, with
            // nothing to make it ask again; so the next one is asked for here, a few times.
            for _ in 0 ..< 4 where client.hasMoreHomeSections {
                let answer = try await client.getHomeContinuation() ?? []
                guard generation == self.generation else { return }
                let known = Set(((self.loader.value ?? []) + self.moreSections).map(\.id))
                let fresh = answer.filter { !known.contains($0.id) }
                self.moreSections += fresh
                if !fresh.isEmpty {
                    break
                }
            }
            self.hasMore = client.hasMoreHomeSections
        } catch {
            // Cancelled when the end of the page left the screen: the client keeps its place,
            // and the end asks again when it is back.
            guard !Task.isCancelled, generation == self.generation else { return }
            self.hasMore = false
        }
    }
}

// MARK: - MusicSectionShelf

/// One of YouTube Music's shelves. A chart of songs, on a page that lists charts, is a numbered
/// list, as on the Mac.
struct MusicSectionShelf: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let section: HomeSection
    var listsCharts = false

    var body: some View {
        let songs = self.section.items.compactMap { item -> Song? in
            if case let .song(song) = item {
                return song
            }
            return nil
        }
        if self.listsCharts, self.section.isChart, !songs.isEmpty, songs.count == self.section.items.count {
            VStack(alignment: .leading, spacing: 10) {
                Text(self.section.title)
                    .font(.title3.weight(.semibold))
                LazyVStack(spacing: 12) {
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        SongRow(song: song, rank: index + 1) {
                            // A chart's song plays, and then a radio from it, as on the Mac.
                            MusicPlayback.startRadio(from: song, client: self.services.musicClient, player: self.player, auth: self.authService)
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
        } else {
            MusicShelf(title: self.section.title) {
                ForEach(Array(self.section.items.enumerated()), id: \.element.id) { index, item in
                    MusicItemCard(item: item)
                        // A chart's cards carry their place in it, as on the Mac, wherever the
                        // chart is a shelf.
                        .overlay(alignment: .topLeading) {
                            if self.section.isChart {
                                Text(verbatim: "\(index + 1)")
                                    .font(.caption.weight(.bold).monospacedDigit())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .glassEffect(.regular, in: .capsule)
                                    .padding(6)
                                    .allowsHitTesting(false)
                            }
                        }
                }
            }
        }
    }
}

// MARK: - MusicLibraryScreen

/// The account's music: liked songs, playlists, albums, artists and podcasts.
struct MusicLibraryScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @Environment(AppRouter.self) private var router

    @State private var loader = Loader<PlaylistParser.LibraryContent>()
    /// The library's changes made in the app (`MusicLibraryChanges`) that the page on screen
    /// was read after.
    @State private var readRevision = 0

    var body: some View {
        RefreshableScrollView {
            await self.reload()
        } content: {
            if !self.authService.hasPersonalAccount {
                SignInPrompt(message: String(localized: "Sign in for your library"))
            } else if let library = self.loader.value {
                self.content(library)
            } else {
                PageStateView(state: self.loader.state, isEmpty: true) {
                    await self.reload()
                } empty: {
                    EmptyView()
                }
            }
        }
        .arrives(self.authService.hasPersonalAccount && self.loader.value != nil)
        .navigationTitle(String(localized: "Library"))
        .toolbar {
            ModeToolbarItem()
            AccountToolbarItem()
        }
        .task(id: self.authService.hasPersonalAccount) {
            guard self.authService.hasPersonalAccount else { return }
            // Each time the Library comes on screen. Read again if an artist was subscribed
            // to or a podcast added since, somewhere else in the app.
            let revision = MusicLibraryChanges.shared.revision
            if self.loader.value != nil, revision != self.readRevision {
                await self.reload()
            } else {
                await self.loader.load {
                    try await self.services.musicClient.getLibraryContent()
                }
            }
            guard !Task.isCancelled else { return }
            self.readRevision = revision
        }
    }

    private func content(_ library: PlaylistParser.LibraryContent) -> some View {
        LazyVStack(alignment: .leading, spacing: 28) {
            VStack(spacing: 12) {
                self.row(String(localized: "Liked Music"), systemImage: "heart.fill", color: .pink, to: .musicLikedSongs)
                self.row(String(localized: "History"), systemImage: "clock.arrow.circlepath", color: .indigo, to: .musicHistory)
            }

            if library.playlists.isEmpty, library.albums.isEmpty, library.artists.isEmpty, library.podcastShows.isEmpty {
                // Said, as on the Mac, where the page would end under its two rows.
                Text(String(localized: "Your library is empty"))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
            }
            if !library.playlists.isEmpty {
                MusicShelf(title: String(localized: "Playlists")) {
                    ForEach(library.playlists) { playlist in
                        MusicItemCard(item: .playlist(playlist))
                    }
                }
            }
            if !library.albums.isEmpty {
                MusicShelf(title: String(localized: "Albums")) {
                    ForEach(library.albums) { album in
                        MusicItemCard(item: .album(album))
                    }
                }
            }
            if !library.artists.isEmpty {
                MusicShelf(title: String(localized: "Artists")) {
                    ForEach(library.artists) { artist in
                        MusicItemCard(item: .artist(artist))
                    }
                }
            }
            if !library.podcastShows.isEmpty {
                MusicShelf(title: String(localized: "Podcasts")) {
                    ForEach(library.podcastShows) { show in
                        PodcastItemCard(item: .show(show))
                    }
                }
            }
        }
        .padding(.vertical, 12)
    }

    /// The way to a list the account has without making it: what it liked, what it heard.
    private func row(_ title: String, systemImage: String, color: Color, to route: MobileRoute) -> some View {
        Button {
            self.router.open(route)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(.white)
                    .frame(width: 56, height: 56)
                    .background(color.gradient, in: .rect(cornerRadius: 12))
                    .accessibilityHidden(true)
                Text(title)
                    .font(.headline)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
    }

    private func reload() async {
        guard self.authService.hasPersonalAccount else { return }
        await self.loader.reload {
            try await self.services.musicClient.getLibraryContent()
        }
    }
}
