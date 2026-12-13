import SwiftUI

// MARK: - LyricsSheet

/// The lyrics of what plays, from LRCLib, as on the Mac: synced lines follow the song and seek
/// it when tapped; when the wrong song or none was found, the viewer types what to look for.
///
/// The sheet goes on to the next song with the player, and a song's lyrics, once found, are
/// kept while that song plays, so closing the sheet and opening it again asks nothing twice.
struct LyricsSheet: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(\.dismiss) private var dismiss

    /// What the page showed when the sheet was opened, until the player says what it plays.
    let video: YouTubeVideo

    @State private var model: YouTubeLyricsViewModel?

    var body: some View {
        let playing = self.player.currentVideo ?? self.video
        NavigationStack {
            // A view of its own, and not a `Group`: with no model yet a group holds nothing, and
            // the task that makes the model, the title and Done were all put on that nothing.
            ZStack {
                if let model = self.model {
                    LyricsPage(model: model)
                        .id(model.videoId)
                        .transition(.opacity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(.easeOut(duration: 0.2), value: self.model?.videoId)
            .task(id: playing.videoId) {
                self.model = LyricsModels.shared.model(for: playing)
            }
            .navigationTitle(String(localized: "Lyrics"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - LyricsModels

/// The lyrics lookup of the song that plays, kept between two openings of the sheet.
@MainActor
final class LyricsModels {
    static let shared = LyricsModels()

    private var last: YouTubeLyricsViewModel?

    func model(for video: YouTubeVideo) -> YouTubeLyricsViewModel {
        if let last = self.last, last.videoId == video.videoId {
            return last
        }
        self.last?.cancel()
        let model = YouTubeLyricsViewModel(videoId: video.videoId, title: video.title, channelName: video.channelName)
        self.last = model
        return model
    }
}

// MARK: - LyricsPage

private struct LyricsPage: View {
    @Environment(YouTubePlayerService.self) private var player

    let model: YouTubeLyricsViewModel

    @State private var searchText = ""
    @FocusState private var searchIsFocused: Bool

    var body: some View {
        VStack(spacing: 0) {
            self.content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            if case let .found(match) = self.model.state {
                Divider()
                self.footer(match)
            }
        }
        .animation(.easeOut(duration: 0.2), value: self.model.state)
        // The song's length tells a live take or a remix from the song itself, so the lookup
        // waits for the player to know it.
        .task(id: self.duration != nil) {
            guard self.model.state == .idle, let duration = self.duration else { return }
            self.model.durationProvider = { [player, videoId = self.model.videoId] in
                Self.duration(of: videoId, player: player)
            }
            self.model.find(duration: duration)
        }
    }

    /// How long the song is, once the player is on it and knows.
    private var duration: TimeInterval? {
        Self.duration(of: self.model.videoId, player: self.player)
    }

    private static func duration(of videoId: String, player: YouTubePlayerService) -> TimeInterval? {
        guard player.currentVideo?.videoId == videoId, player.duration > 0 else { return nil }
        return player.duration
    }

    @ViewBuilder
    private var content: some View {
        switch self.model.state {
        case .idle, .searching:
            VStack(spacing: 14) {
                ProgressView()
                self.note(String(localized: "Looking for “\(self.model.query.text)” on LRCLib…"))
            }
            .padding(24)
            .transition(.opacity)
        case let .found(match):
            self.lyrics(match)
                .transition(.opacity)
        case .notFound, .failed, .editing:
            VStack(spacing: 16) {
                if self.model.state == .failed {
                    self.note(String(localized: "Couldn’t reach LRCLib."))
                } else if self.model.state == .notFound {
                    self.note(String(localized: "No lyrics found for “\(self.model.query.text)”."))
                }
                self.searchField
            }
            .padding(24)
            .frame(maxHeight: .infinity, alignment: .top)
            .transition(.opacity)
        }
    }

    @ViewBuilder
    private func lyrics(_ match: YouTubeLyricsLookup.Match) -> some View {
        switch match.lyrics {
        case let .synced(synced):
            SyncedLyricsFollowingPlayer(lyrics: synced, videoId: self.model.videoId, offset: self.model.offset)
        case let .plain(plain):
            ScrollView {
                Text(plain.text)
                    .font(.title3.weight(.medium))
                    .multilineTextAlignment(.center)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity)
                    .padding(24)
            }
        case .unavailable:
            self.note(String(localized: "No lyrics found for “\(self.model.query.text)”."))
                .padding(24)
        }
    }

    /// Which song the lines are of, the timing for a video whose intro shifts them, and the
    /// way back to the search.
    private func footer(_ match: YouTubeLyricsLookup.Match) -> some View {
        HStack(spacing: 10) {
            Text(self.matchTitle(match))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if case .synced = match.lyrics {
                self.offsetControls
            }
            Menu {
                Button(String(localized: "Search Again…"), systemImage: "magnifyingglass") {
                    self.searchText = self.model.query.text
                    self.model.showSearch()
                    self.searchIsFocused = true
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.title3)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(String(localized: "Lyrics Options"))
        }
        .padding(.leading, 16)
        .padding(.trailing, 4)
    }

    private var offsetControls: some View {
        HStack(spacing: 0) {
            Button {
                HapticService.toggle()
                self.model.adjustOffset(by: -YouTubeLyricsViewModel.offsetStep)
            } label: {
                Image(systemName: "minus")
                    .frame(width: 40, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(String(localized: "Show Lines Earlier"))

            Button {
                HapticService.toggle()
                self.model.resetOffset()
            } label: {
                Text(YouTubeLyricsViewModel.offsetText(self.model.offset))
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 46, minHeight: 44)
                    .contentShape(.rect)
                    .contentTransition(.numericText())
            }
            .disabled(self.model.offset == 0)

            Button {
                HapticService.toggle()
                self.model.adjustOffset(by: YouTubeLyricsViewModel.offsetStep)
            } label: {
                Image(systemName: "plus")
                    .frame(width: 40, height: 44)
                    .contentShape(.rect)
            }
            .accessibilityLabel(String(localized: "Show Lines Later"))
        }
        .buttonStyle(.pressableSymbol)
        .animation(.snappy(duration: 0.2), value: self.model.offset)
    }

    private var searchField: some View {
        TextField(String(localized: "Artist and song"), text: self.$searchText)
            .textInputAutocapitalization(.words)
            .autocorrectionDisabled()
            .submitLabel(.search)
            .focused(self.$searchIsFocused)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .glassEffect(.regular, in: .rect(cornerRadius: 14))
            .onSubmit {
                self.model.search(self.searchText, duration: self.duration)
            }
            .onAppear {
                if self.searchText.isEmpty {
                    self.searchText = self.model.query.text
                }
            }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.subheadline)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity)
    }

    private func matchTitle(_ match: YouTubeLyricsLookup.Match) -> String {
        let song = [match.artistName, match.trackName].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")
        return String(localized: "\(song) · LRCLib")
    }
}

// MARK: - SyncedLyricsFollowingPlayer

/// Synced lines following the player; only this part redraws as the song plays.
private struct SyncedLyricsFollowingPlayer: View {
    @Environment(YouTubePlayerService.self) private var player

    let lyrics: SyncedLyrics
    let videoId: String
    /// Seconds the lines come later in the video than LRCLib says.
    let offset: TimeInterval

    var body: some View {
        let timeMs = self.timeMs
        SyncedLyricsDisplayView(
            lyrics: self.lyrics,
            currentLineIndex: timeMs.flatMap { self.lyrics.currentLineIndex(at: $0) },
            displayTimeMs: timeMs,
            onSeek: { lineMs in
                guard self.player.currentVideo?.videoId == self.videoId else { return }
                HapticService.toggle()
                self.player.seek(to: max(0, Double(lineMs) / 1000 + self.offset))
            }
        )
    }

    private var timeMs: Int? {
        guard self.player.currentVideo?.videoId == self.videoId else { return nil }
        return Int((self.player.progress - self.offset) * 1000)
    }
}
