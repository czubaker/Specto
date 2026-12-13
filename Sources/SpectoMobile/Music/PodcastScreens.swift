import SwiftUI

// MARK: - PodcastsScreen

/// YouTube Music's podcasts: shelves of shows and of episodes, on the Mac's own model.
struct PodcastsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService

    @State private var model: PodcastsViewModel?
    /// The end of the page asked for more several times and got no new shelf.
    @State private var gaveUpOnMore = false

    var body: some View {
        RefreshableScrollView {
            self.gaveUpOnMore = false
            await self.model?.refresh()
        } content: {
            let sections = self.model?.sections ?? []
            LazyVStack(alignment: .leading, spacing: 28) {
                if sections.isEmpty {
                    // Where YouTube Music has no podcasts the page loads empty.
                    PageStateView(state: self.model?.loadingState ?? .idle, isEmpty: true) {
                        await self.model?.refresh()
                    } empty: {
                        ContentUnavailableView(String(localized: "Nothing to show"), systemImage: "mic")
                    }
                }
                ForEach(sections) { section in
                    MusicShelf(title: section.title) {
                        ForEach(section.items) { item in
                            PodcastItemCard(item: item)
                        }
                    }
                }
                if self.model?.hasMoreSections == true, !sections.isEmpty, !self.gaveUpOnMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .task(id: sections.count) {
                            await self.loadMore(after: sections.count)
                        }
                }
            }
            .padding(.vertical, 12)
            .arrives(!sections.isEmpty)
        }
        .navigationTitle(String(localized: "Podcasts"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: self.authService.state.isInitializing) {
            // Asked before the saved sign-in has been read, the page is a stranger's.
            guard !self.authService.state.isInitializing else { return }
            if self.model == nil {
                self.model = PodcastsViewModel(client: self.services.musicClient)
            }
            if self.model?.loadingState == .idle {
                await self.model?.load()
            }
        }
    }

    /// An answer without a new shelf leaves the end of the page where it is, with nothing to
    /// make it ask again; so the next one is asked for here, a few times.
    private func loadMore(after count: Int) async {
        guard let model = self.model else { return }
        for _ in 0 ..< 4 where model.hasMoreSections && model.sections.count == count {
            await model.loadMore()
            guard !Task.isCancelled else { return }
        }
        if model.hasMoreSections, model.sections.count == count {
            self.gaveUpOnMore = true
        }
    }
}

// MARK: - PodcastItemCard

/// What a shelf of podcasts holds: a show opens its page, an episode plays.
struct PodcastItemCard: View {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let item: PodcastSectionItem

    var body: some View {
        switch self.item {
        case let .show(show):
            MusicCard(title: show.title, subtitle: show.author, imageURL: show.thumbnailURL) {
                self.router.open(.podcastShow(show))
            }
            .disabled(!show.hasNavigableId)
            .contextMenu {
                PodcastShowLinkItems(show: show)
            }
        case let .episode(episode):
            let play = {
                MusicPlayback.play([episode.playbackSong], at: 0, player: self.player, auth: self.authService)
            }
            Button(action: play) {
                PodcastEpisodeCardLabel(episode: episode)
            }
            .buttonStyle(.pressable)
            .contextMenu {
                PodcastEpisodeMenuItems(episode: episode, play: play)
            }
        }
    }
}

// MARK: - PodcastEpisodeCardLabel

/// An episode on a shelf: its cover over its title, whose show it is and when it came out, and
/// how far it was heard.
private struct PodcastEpisodeCardLabel: View {
    let episode: PodcastEpisode

    private static let size: CGFloat = 150

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            RemoteImage(url: self.episode.thumbnailURL, targetSize: CGSize(width: Self.size, height: Self.size))
                .frame(width: Self.size, height: Self.size)
                .clipShape(.rect(cornerRadius: 10))
            Text(self.episode.title)
                .font(.subheadline.weight(.medium))
                .lineLimit(2)
                .multilineTextAlignment(.leading)
            let caption = [self.episode.showTitle, self.episode.publishedDate].compactMap(\.self).joined(separator: " · ")
            if !caption.isEmpty {
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if self.episode.playbackProgress > 0 {
                ProgressView(value: min(self.episode.playbackProgress, 1))
                    .tint(self.episode.isPlayed ? Color.secondary : nil)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: Self.size, alignment: .leading)
        .contentShape(.rect)
    }
}

// MARK: - PodcastEpisodeMenuItems

/// What a long press on an episode offers: the Mac's episode menu.
struct PodcastEpisodeMenuItems: View {
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player

    let episode: PodcastEpisode
    let play: () -> Void
    /// Off on the show's own page.
    var showsViewPodcast = true

    var body: some View {
        let video = YouTubeVideo(song: self.episode.playbackSong)
        Button(String(localized: "Play"), systemImage: "play", action: self.play)
        if self.player.currentVideo != nil {
            Button(String(localized: "Play Next"), systemImage: "text.line.first.and.arrowtriangle.forward") {
                MusicPlayback.noteQueued(video)
                self.player.playNext(video)
            }
            Button(String(localized: "Add to Queue"), systemImage: "text.line.last.and.arrowtriangle.forward") {
                MusicPlayback.noteQueued(video)
                self.player.addToQueue(video)
            }
        }
        if self.showsViewPodcast, let showId = self.episode.showBrowseId, let showTitle = self.episode.showTitle {
            Section {
                Button(String(localized: "View Podcast"), systemImage: "mic") {
                    // Without the episode's picture: the show's page has the show's own cover.
                    self.router.open(.podcastShow(PodcastShow(
                        id: showId,
                        title: showTitle,
                        author: nil,
                        description: nil,
                        thumbnailURL: nil,
                        episodeCount: nil
                    )))
                }
            }
        }
        if let url = video.shareURL {
            Section {
                ShareLink(item: url) {
                    Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                }
                Button(String(localized: "Copy Link"), systemImage: "link") {
                    UIPasteboard.general.url = url
                    HapticService.toggle()
                }
            }
        }
    }
}

// MARK: - PodcastShowLinkItems

/// Share and Copy Link for a show.
struct PodcastShowLinkItems: View {
    let show: PodcastShow

    var body: some View {
        if let url = self.show.link {
            MusicLinkItems(url: url)
        }
    }
}

extension PodcastShow {
    /// The show's page on YouTube Music, as the Mac shares it.
    var link: URL? {
        guard self.hasNavigableId,
              let id = self.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else { return nil }
        return URL(string: "https://music.youtube.com/browse/\(id)")
    }
}

// MARK: - PodcastShowScreen

/// A podcast: its cover, Play Latest and Add to Library, and its episodes, more of them as the
/// list is read to its end.
struct PodcastShowScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    /// What the link here knew of the show: always its name, not always more.
    let show: PodcastShow

    @State private var loader = Loader<PodcastShowDetail>()
    @State private var moreEpisodes: [PodcastEpisode] = []
    @State private var continuation: String?
    @State private var isLoadingMore = false
    /// The next page of episodes failed to load: a button asks for it again.
    @State private var pagingFailed = false
    /// Whether the show is in the account's library, once the button said otherwise than YouTube.
    @State private var subscribedOverride: Bool?
    @State private var isSubscribing = false
    @State private var subscriptionError: String?

    var body: some View {
        let episodes = self.episodes
        ScrollView {
            LazyVStack(spacing: 22) {
                self.header(episodes: episodes)
                // Lazy, so that the end of the list asks for the next page when it is reached,
                // not when the page opens.
                LazyVStack(alignment: .leading, spacing: 14) {
                    if self.loader.value != nil {
                        self.episodeList(episodes)
                    } else {
                        PageStateView(state: self.loader.state, isEmpty: true) {
                            await self.reload()
                        } empty: {
                            EmptyView()
                        }
                    }
                }
                .padding(.horizontal, 16)
                .arrives(self.loader.value != nil)
            }
            .padding(.vertical, 12)
        }
        .navigationTitle(self.show.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let url = self.show.link {
                ToolbarItem(placement: .topBarTrailing) {
                    ShareLink(item: url) {
                        Label(String(localized: "Share"), systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        .task {
            await self.loader.load {
                try await self.services.musicClient.getPodcastShow(browseId: self.show.id)
            }
            if self.continuation == nil, self.moreEpisodes.isEmpty {
                self.continuation = self.loader.value?.continuationToken
            }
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

    /// The episodes YouTube listed first and the pages after them, each episode once.
    private var episodes: [PodcastEpisode] {
        var seen = Set<String>()
        return ((self.loader.value?.episodes ?? []) + self.moreEpisodes).filter { seen.insert($0.id).inserted }
    }

    private var isSubscribed: Bool {
        self.subscribedOverride ?? self.loader.value?.isSubscribed ?? false
    }

    private func header(episodes: [PodcastEpisode]) -> some View {
        let loaded = self.loader.value?.show
        let author = self.show.author ?? loaded?.author
        let description = loaded?.description ?? self.show.description
        return VStack(spacing: 12) {
            if let imageURL = self.show.thumbnailURL ?? loaded?.thumbnailURL {
                RemoteImage(url: imageURL, targetSize: CGSize(width: 220, height: 220))
                    .frame(width: 220, height: 220)
                    .clipShape(.rect(cornerRadius: 16))
                    .shadow(color: .black.opacity(0.25), radius: 18, y: 8)
            }
            Text(self.show.title)
                .font(.title2.weight(.bold))
                .multilineTextAlignment(.center)
            if let author, !author.isEmpty {
                Text(author)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            if let description, !description.isEmpty {
                Text(description)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(4)
                    .multilineTextAlignment(.center)
            }
            if self.loader.value != nil {
                self.actions(episodes: episodes)
                    .padding(.horizontal, MusicLayout.headerButtonOutset)
                    .transition(.opacity)
            }
        }
        .padding(.horizontal, MusicLayout.headerMargin)
        .frame(maxWidth: 520)
        .frame(maxWidth: .infinity)
        .animation(.smooth(duration: 0.3), value: self.loader.value != nil)
    }

    private func actions(episodes: [PodcastEpisode]) -> some View {
        HStack(spacing: 12) {
            if !episodes.isEmpty {
                Button {
                    self.play(episodes, at: 0)
                } label: {
                    Label(String(localized: "Play Latest"), systemImage: "play.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.glassProminent)
            }
            if self.authService.hasPersonalAccount {
                Button {
                    Task { await self.toggleSubscription() }
                } label: {
                    Label(
                        self.isSubscribed ? String(localized: "In Library") : String(localized: "Add to Library"),
                        systemImage: self.isSubscribed ? "checkmark" : "plus"
                    )
                    .frame(maxWidth: .infinity)
                    .contentTransition(.symbolEffect(.replace))
                }
                .buttonStyle(.glass)
                .disabled(self.isSubscribing)
            }
        }
        .font(.headline)
        .controlSize(.large)
        .padding(.top, 4)
    }

    @ViewBuilder
    private func episodeList(_ episodes: [PodcastEpisode]) -> some View {
        Text(String(localized: "Episodes"))
            .font(.title3.weight(.semibold))
        ForEach(Array(episodes.enumerated()), id: \.element.id) { index, episode in
            let play = { self.play(episodes, at: index) }
            PodcastEpisodeRow(episode: episode, play: play)
                .contextMenu {
                    PodcastEpisodeMenuItems(episode: episode, play: play, showsViewPodcast: false)
                }
            Divider()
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
                    // By the page's token: a page of episodes already listed still leads to the
                    // next.
                    .task(id: self.continuation) {
                        await self.loadMore()
                    }
            }
        }
    }

    /// Plays an episode and queues the ones after it.
    private func play(_ episodes: [PodcastEpisode], at index: Int) {
        MusicPlayback.play(episodes.map(\.playbackSong), at: index, player: self.player, auth: self.authService)
    }

    private func reload() async {
        self.moreEpisodes = []
        self.pagingFailed = false
        self.subscribedOverride = nil
        await self.loader.reload {
            try await self.services.musicClient.getPodcastShow(browseId: self.show.id)
        }
        self.continuation = self.loader.value?.continuationToken
    }

    private func loadMore() async {
        guard let token = self.continuation, !self.isLoadingMore else { return }
        self.isLoadingMore = true
        defer { self.isLoadingMore = false }
        do {
            let page = try await self.services.musicClient.getPodcastEpisodesContinuation(token: token)
            self.moreEpisodes += page.episodes
            self.continuation = page.continuationToken
        } catch {
            // Cancelled when the end of the list left the screen (a page opened over it):
            // the episodes after it are asked for again when it is back. Failed otherwise: the
            // list keeps its place, and a button asks again.
            guard !Task.isCancelled else { return }
            self.pagingFailed = true
        }
    }

    /// Adds the show to the account's library, or takes it out: the Mac's own calls.
    private func toggleSubscription() async {
        guard !self.isSubscribing else { return }
        self.isSubscribing = true
        defer { self.isSubscribing = false }
        let subscribe = !self.isSubscribed
        do {
            if subscribe {
                try await self.services.musicClient.subscribeToPodcast(showId: self.show.id)
            } else {
                try await self.services.musicClient.unsubscribeFromPodcast(showId: self.show.id)
            }
            HapticService.toggle()
            withAnimation(.snappy) {
                self.subscribedOverride = subscribe
            }
            MusicLibraryChanges.shared.note()
        } catch is CancellationError {
            return
        } catch {
            self.subscriptionError = error.localizedDescription
        }
    }
}

// MARK: - PodcastEpisodeRow

/// An episode on its show's page: the cover, the title with the length beside it, what it is
/// about, when it came out, and how far it was heard.
private struct PodcastEpisodeRow: View {
    @Environment(YouTubePlayerService.self) private var player

    let episode: PodcastEpisode
    let play: () -> Void

    var body: some View {
        let isCurrent = self.player.currentVideo?.videoId == self.episode.id
        Button(action: self.play) {
            HStack(alignment: .top, spacing: 12) {
                RemoteImage(url: self.episode.thumbnailURL, targetSize: CGSize(width: 72, height: 72))
                    .frame(width: 72, height: 72)
                    .clipShape(.rect(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(self.episode.title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                    if let description = self.episode.description, !description.isEmpty {
                        Text(description)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    self.caption(isCurrent: isCurrent)
                    if self.episode.playbackProgress > 0, !self.episode.isPlayed {
                        ProgressView(value: min(self.episode.playbackProgress, 1))
                            .accessibilityHidden(true)
                    }
                }
                Spacer(minLength: 0)
            }
            .contentShape(.rect)
        }
        .buttonStyle(.pressableRow)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }

    private func caption(isCurrent: Bool) -> some View {
        HStack(spacing: 6) {
            let details = [self.episode.publishedDate, self.episode.formattedDuration].compactMap(\.self).joined(separator: " · ")
            if !details.isEmpty {
                Text(details)
                    .monospacedDigit()
            }
            Spacer(minLength: 4)
            if isCurrent {
                Image(systemName: "waveform")
                    .symbolEffect(.variableColor.iterative, isActive: self.player.isPlaying)
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            } else if self.episode.isPlayed {
                Label(String(localized: "Played"), systemImage: "checkmark.circle.fill")
            }
        }
        .font(.caption)
        .foregroundStyle(.secondary)
    }
}
