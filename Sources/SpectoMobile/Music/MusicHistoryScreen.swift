import SwiftUI

// MARK: - MusicHistoryScreen

/// What the account has listened to on YouTube Music, day by day, on the Mac's own model of it.
struct MusicHistoryScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    @State private var model: HistoryViewModel?
    /// The end of the list asked for more several times and got no new day: a button asks next.
    @State private var gaveUpOnMore = false

    var body: some View {
        RefreshableScrollView {
            self.gaveUpOnMore = false
            await self.model?.refresh()
        } content: {
            if !self.authService.hasPersonalAccount {
                SignInPrompt(message: String(localized: "Sign in for your library"))
            } else {
                self.days(self.model?.sections ?? [])
            }
        }
        // The name of the Library's row that opens it.
        .navigationTitle(String(localized: "History"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: self.authService.hasPersonalAccount) {
            guard self.authService.hasPersonalAccount else {
                // Signed out: the next account must not find this one's history here.
                self.model?.reset()
                return
            }
            let model = self.model ?? HistoryViewModel(client: self.services.musicClient)
            self.model = model
            if model.loadingState == .idle {
                await model.load()
                // What is playing now is already in the list, or is not history yet.
                model.syncObservedPlayback(videoId: self.player.currentVideo?.videoId)
            }
        }
        // A new song lands in the history a few seconds after it starts: the Mac's own wait.
        .onChange(of: self.player.currentVideo?.videoId) { _, videoId in
            self.model?.schedulePlaybackRefreshIfNeeded(for: videoId)
        }
    }

    private func days(_ sections: [HomeSection]) -> some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            if sections.isEmpty {
                PageStateView(state: self.model?.loadingState ?? .idle, isEmpty: true) {
                    await self.model?.load()
                } empty: {
                    ContentUnavailableView(String(localized: "No history"), systemImage: "clock.arrow.circlepath")
                }
            }
            ForEach(sections) { section in
                let songs = section.items.compactMap { item -> Song? in
                    if case let .song(song) = item {
                        song
                    } else {
                        nil
                    }
                }
                if !songs.isEmpty {
                    Text(section.title)
                        .font(.title3.weight(.semibold))
                        .padding(.top, 10)
                    ForEach(Array(songs.enumerated()), id: \.offset) { index, song in
                        SongRow(song: song) {
                            MusicPlayback.play(songs, at: index, player: self.player, auth: self.authService)
                        }
                    }
                }
            }
            if self.model?.hasMoreSections == true, !sections.isEmpty {
                if self.gaveUpOnMore {
                    // Offline, or YouTube Music kept answering with nothing: not the list's end.
                    Button(String(localized: "Load More")) {
                        // The spinner comes back, and asks.
                        self.gaveUpOnMore = false
                    }
                    .buttonStyle(.glass)
                    .frame(maxWidth: .infinity)
                } else {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .task(id: sections.count) {
                            await self.loadMore(after: sections.count)
                        }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .arrives(!sections.isEmpty)
    }

    /// An answer without a new day leaves the end of the list where it is, with nothing to make
    /// it ask again; so the next one is asked for here, a few times.
    private func loadMore(after count: Int) async {
        guard let model = self.model else { return }
        for _ in 0 ..< 4 where model.hasMoreSections && model.sections.count == count {
            // The model gives no next page while it refreshes the first, which is short.
            while model.isRefreshingHistory {
                try? await Task.sleep(for: .milliseconds(200))
                guard !Task.isCancelled else { return }
            }
            await model.loadMore()
            guard !Task.isCancelled else { return }
        }
        if model.hasMoreSections, model.sections.count == count {
            self.gaveUpOnMore = true
        }
    }
}
