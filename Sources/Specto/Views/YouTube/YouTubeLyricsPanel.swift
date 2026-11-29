import SwiftUI

// MARK: - YouTubeLyricsPanel

/// The song's lyrics beside a music video, from LRCLib: synced lines follow
/// the video and seek it when clicked. The watch page owns the lookup and
/// shows this panel once lyrics are found (Find Lyrics in the account menu,
/// or Find Lyrics Automatically in Settings), or once the user searches by
/// hand. Adapted from KasetPlus (github.com/Yoddikko/kasetPlus, MIT).
struct YouTubeLyricsPanel: View {
    let model: YouTubeLyricsViewModel

    @State private var searchText = ""

    /// "3:33" or "1:02:03" in seconds.
    static func seconds(fromLength text: String) -> TimeInterval? {
        let parts = text.split(separator: ":").map { Int($0.trimmingCharacters(in: .whitespaces)) }
        guard (2 ... 3).contains(parts.count), !parts.contains(nil) else { return nil }
        return TimeInterval(parts.compactMap(\.self).reduce(0) { $0 * 60 + $1 })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                Text("Lyrics", comment: "Header of the lyrics panel beside a YouTube video")
                    .font(.headline)
                Spacer(minLength: 8)
                if self.model.state == .searching {
                    ProgressView()
                        .controlSize(.small)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)

            Divider()

            self.content
        }
        .frame(height: self.isShowingLyrics ? 420 : nil)
        .youtubeWatchPanel()
    }

    @ViewBuilder
    private var content: some View {
        switch self.model.state {
        case .idle:
            // Not shown: the page brings the panel in once there's something.
            EmptyView()
        case .searching:
            self.note(String(localized: "Looking for “\(self.model.query.text)” on LRCLib…"))
                .padding(12)
        case let .found(match):
            self.lyrics(match)
        case .notFound, .failed, .editing:
            VStack(alignment: .leading, spacing: 10) {
                if self.model.state == .failed {
                    self.note(String(localized: "Couldn’t reach LRCLib."))
                } else if self.model.state == .notFound {
                    self.note(String(localized: "No lyrics found for “\(self.model.query.text)”."))
                }
                self.searchField
            }
            .padding(12)
        }
    }

    private func lyrics(_ match: YouTubeLyricsLookup.Match) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            switch match.lyrics {
            case let .synced(synced):
                YouTubeSyncedLyrics(lyrics: synced, videoId: self.model.videoId, offset: self.model.offset)
            case let .plain(plain):
                ScrollView {
                    Text(plain.text)
                        .font(.system(size: 13))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(12)
                }
            case .unavailable:
                EmptyView()
            }

            Divider()
            HStack(spacing: 6) {
                Text(self.matchTitle(match))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if case .synced = match.lyrics {
                    self.offsetControls
                }
                Menu {
                    Button(String(localized: "Search Again…")) {
                        self.searchText = self.model.query.text
                        self.model.showSearch()
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel(String(localized: "Lyrics Options"))
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }

    /// Earlier / the offset / Later, for videos whose intro shifts the lines.
    private var offsetControls: some View {
        HStack(spacing: 2) {
            Button {
                self.model.adjustOffset(by: -YouTubeLyricsViewModel.offsetStep)
            } label: {
                Image(systemName: "minus")
            }
            .help(String(localized: "Show Lines Earlier"))
            .accessibilityLabel(String(localized: "Show Lines Earlier"))

            Button {
                self.model.resetOffset()
            } label: {
                Text(Self.offsetText(self.model.offset))
                    .font(.caption.monospacedDigit())
                    .frame(minWidth: 42)
            }
            .help(String(localized: "Lyrics Timing (click to reset)"))
            .disabled(self.model.offset == 0)

            Button {
                self.model.adjustOffset(by: YouTubeLyricsViewModel.offsetStep)
            } label: {
                Image(systemName: "plus")
            }
            .help(String(localized: "Show Lines Later"))
            .accessibilityLabel(String(localized: "Show Lines Later"))
        }
        .buttonStyle(.borderless)
        .controlSize(.small)
    }

    /// "+1.5 s", "−0.5 s", "0 s".
    static func offsetText(_ offset: TimeInterval) -> String {
        let value = abs(offset).formatted(.number.precision(.fractionLength(0 ... 1)))
        let sign = offset > 0 ? "+" : offset < 0 ? "−" : ""
        return String(localized: "\(sign)\(value) s")
    }

    private var searchField: some View {
        TextField(String(localized: "Artist and song"), text: self.$searchText)
            .textFieldStyle(.roundedBorder)
            .controlSize(.small)
            .onSubmit {
                self.model.search(self.searchText, duration: self.model.durationProvider?())
            }
            .onAppear {
                if self.searchText.isEmpty {
                    self.searchText = self.model.query.text
                }
            }
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 12))
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func matchTitle(_ match: YouTubeLyricsLookup.Match) -> String {
        let song = [match.artistName, match.trackName].compactMap(\.self).filter { !$0.isEmpty }.joined(separator: " — ")
        return String(localized: "\(song) · LRCLib")
    }

    private var isShowingLyrics: Bool {
        if case .found = self.model.state {
            return true
        }
        return false
    }
}

// MARK: - YouTubeSyncedLyrics

/// Synced lines following the video; only this part redraws as it plays.
private struct YouTubeSyncedLyrics: View {
    let lyrics: SyncedLyrics
    let videoId: String
    /// Seconds the lines come later in the video than LRCLib says.
    let offset: TimeInterval

    @Environment(YouTubePlayerService.self) private var youtubePlayer

    var body: some View {
        let timeMs = self.timeMs
        SyncedLyricsDisplayView(
            lyrics: self.lyrics,
            currentLineIndex: timeMs.flatMap { self.lyrics.currentLineIndex(at: $0) },
            displayTimeMs: timeMs,
            onSeek: { lineMs in
                guard self.youtubePlayer.currentVideo?.videoId == self.videoId else { return }
                self.youtubePlayer.seek(to: max(0, Double(lineMs) / 1000 + self.offset))
            }
        )
    }

    private var timeMs: Int? {
        guard self.youtubePlayer.currentVideo?.videoId == self.videoId else { return nil }
        return Int((self.youtubePlayer.progress - self.offset) * 1000)
    }
}
