import SwiftUI

// MARK: - WatchActions

/// What can be done with the video, as symbols without words on two pieces of glass that
/// together are as wide as the page's cards: Like and Dislike on one, and on the other Share,
/// Download, Watch Later, Add to Playlist, Lyrics, and the music player's page. A symbol that is on is
/// filled and takes the app's color. In a window with the Mac's player bar, a button the bar has
/// is left to it (`PlayerBarPlace.shows`).
///
/// A circle of glass for each symbol was tried first (2026-12-10): on the phone they stood as
/// small dots with wide gaps between them, and the row ended short of the page's edge.
struct WatchActions: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let video: YouTubeVideo
    let isCurrent: Bool

    @State private var playerBarPlace = PlayerBarPlace.shared
    @State private var showsPlaylists = false
    @State private var showsLyrics = false
    @State private var downloads = VideoDownloads.shared
    @State private var asksAboutDownload = false
    @State private var choosesDownloadQuality = false

    /// A symbol's share of the glass where the glass is no wider than its symbols need.
    fileprivate static let cell: CGFloat = 54
    /// The least height of the glass; larger text makes it higher.
    fileprivate static let height: CGFloat = 46
    /// The second piece of glass fills the page's width from this many symbols; fewer would
    /// stand too far apart on it.
    private static let fillsFrom = 4
    /// A symbol's widest share of glass that fills the width: a wide screen leaves the rest.
    private static let widestCell: CGFloat = 72

    var body: some View {
        GlassEffectContainer(spacing: 8) {
            HStack(spacing: 10) {
                if self.showsLike || self.showsDislike {
                    self.rating
                        .transition(.opacity)
                }
                self.others
            }
        }
        // Each symbol gives under the finger; the glass under them takes no touches.
        .buttonStyle(.pressableSymbol)
        // Larger text makes the symbols larger, up to where seven of them still fit a small phone.
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.snappy(duration: 0.25), value: self.canChangeAccount)
        .animation(.snappy(duration: 0.25), value: self.leftToBar)
        .sheet(isPresented: self.$showsPlaylists) {
            AddToPlaylistSheet(video: self.video)
                .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: self.$choosesDownloadQuality) {
            DownloadQualitySheet(video: self.video)
        }
        .sheet(isPresented: self.$showsLyrics) {
            LyricsSheet(video: self.video)
                .presentationDetents([.medium, .large])
        }
        // The account menu's Find Lyrics, in a wide iPad window.
        .onChange(of: IPadLyricsRequests.shared.count) {
            if self.hasLyrics {
                self.showsLyrics = true
            }
        }
    }

    /// The rating and Watch Later are the player's to change, and it holds this page's video.
    private var canChangeAccount: Bool {
        self.authService.hasPersonalAccount && self.isCurrent
    }

    /// The page's buttons the window's player bar has, while the bar plays this page's video.
    private var leftToBar: Set<YouTubePlayerBarItem> {
        guard self.isCurrent else { return [] }
        let items: [YouTubePlayerBarItem] = [.like, .dislike, .share, .watchLater, .saveToPlaylist]
        return Set(items.filter { self.playerBarPlace.shows($0) })
    }

    private var showsLike: Bool {
        self.canChangeAccount && !self.leftToBar.contains(.like)
    }

    private var showsDislike: Bool {
        self.canChangeAccount && !self.leftToBar.contains(.dislike)
    }

    private var showsShare: Bool {
        self.video.shareURL != nil && !self.leftToBar.contains(.share)
    }

    private var showsWatchLater: Bool {
        self.canChangeAccount && !self.leftToBar.contains(.watchLater)
    }

    private var showsAddToPlaylist: Bool {
        self.authService.hasPersonalAccount && !self.leftToBar.contains(.saveToPlaylist)
    }

    private var hasLyrics: Bool {
        // A live video has no lyrics to follow.
        self.isCurrent && !self.video.isLive
    }

    /// A live video has no end to download to.
    private var showsDownload: Bool {
        !self.video.isLive
    }

    /// How many symbols the second piece of glass holds.
    private var otherCount: Int {
        [self.showsShare, self.showsDownload, self.showsWatchLater, self.showsAddToPlaylist, self.hasLyrics, true]
            .count(where: \.self)
    }

    /// Like and Dislike, a hairline between them: one of them at most is on.
    private var rating: some View {
        let rating = self.player.currentRating
        return HStack(spacing: 0) {
            if self.showsLike {
                self.likeButton(rating: rating)
            }
            if self.showsLike, self.showsDislike {
                Rectangle()
                    .fill(.separator)
                    .frame(width: 1, height: 20)
                    .accessibilityHidden(true)
            }
            if self.showsDislike {
                self.dislikeButton(rating: rating)
            }
        }
        .glassEffect(.regular, in: .capsule)
    }

    private func likeButton(rating: YouTubeRating) -> some View {
        Button {
            Task { await self.player.toggleLike() }
        } label: {
            WatchActionSymbol(systemImage: rating == .like ? "hand.thumbsup.fill" : "hand.thumbsup", isOn: rating == .like)
        }
        .accessibilityLabel(String(localized: "Like"))
        .accessibilityAddTraits(rating == .like ? .isSelected : [])
    }

    private func dislikeButton(rating: YouTubeRating) -> some View {
        Button {
            Task { await self.player.toggleDislike() }
        } label: {
            WatchActionSymbol(
                systemImage: rating == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown",
                isOn: rating == .dislike
            )
        }
        .accessibilityLabel(String(localized: "Dislike"))
        .accessibilityAddTraits(rating == .dislike ? .isSelected : [])
    }

    /// Everything but the rating, each symbol with the same share of the glass. With four
    /// symbols or more the glass takes the width the rating leaves, so the row ends where the
    /// page's cards end; with fewer (no account) it is as wide as they need.
    private var others: some View {
        let fills = self.otherCount >= Self.fillsFrom
        return HStack(spacing: 0) {
            if self.showsShare, let url = self.video.shareURL {
                ShareLink(item: url) {
                    WatchActionSymbol(systemImage: "square.and.arrow.up", fills: fills)
                }
                .accessibilityLabel(String(localized: "Share"))
            }
            if self.showsDownload {
                self.downloadButton(fills: fills)
            }
            if self.showsWatchLater {
                let isSaved = self.player.isInWatchLater
                Button {
                    Task { await self.player.toggleWatchLater() }
                } label: {
                    WatchActionSymbol(
                        systemImage: isSaved ? "clock.badge.checkmark.fill" : "clock",
                        isOn: isSaved,
                        fills: fills
                    )
                }
                .accessibilityLabel(String(localized: "Watch Later"))
                .accessibilityAddTraits(isSaved ? .isSelected : [])
            }
            if self.showsAddToPlaylist {
                Button {
                    self.showsPlaylists = true
                } label: {
                    WatchActionSymbol(systemImage: "text.badge.plus", fills: fills)
                }
                .accessibilityLabel(String(localized: "Add to Playlist"))
            }
            if self.hasLyrics {
                Button {
                    self.showsLyrics = true
                } label: {
                    WatchActionSymbol(systemImage: "quote.bubble", fills: fills)
                }
                .accessibilityLabel(String(localized: "Lyrics"))
            }
            // The same thing on the music player's page: its cover and the big buttons.
            Button {
                PlayerPageChoice.shared.pick(.music)
            } label: {
                WatchActionSymbol(systemImage: "music.note", fills: fills)
            }
            .accessibilityLabel(String(localized: "Music"))
        }
        .frame(maxWidth: fills ? CGFloat(self.otherCount) * Self.widestCell : nil)
        .glassEffect(.regular, in: .capsule)
    }

    /// How much of this video has arrived, while it is the one being downloaded.
    private func downloadProgress(_ status: DownloadedVideo.Status?) -> Double? {
        guard status == .downloading, self.downloads.activeVideoId == self.video.videoId else { return nil }
        return self.downloads.progress
    }

    /// Download: a tap asks in which quality. Once the video is listed, a tap asks what to do with it:
    /// cancel it, try a failed one again, or remove the file.
    private func downloadButton(fills: Bool) -> some View {
        let status = self.downloads.status(of: self.video.videoId)
        return Button {
            if status == nil {
                self.choosesDownloadQuality = true
            } else {
                self.asksAboutDownload = true
            }
        } label: {
            WatchActionSymbol(systemImage: DownloadSymbol.name(for: status), isOn: status == .finished, fills: fills)
                .overlay {
                    // How far the download has come, drawn around the symbol.
                    if let progress = self.downloadProgress(status) {
                        Circle()
                            .trim(from: 0, to: max(0.03, progress))
                            .stroke(PackageResourceLookup.brandAccent, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                            .frame(width: 31, height: 31)
                            .animation(.linear(duration: 0.3), value: progress)
                            .allowsHitTesting(false)
                    }
                }
        }
        .accessibilityLabel(String(localized: "Download"))
        .accessibilityValue(self.downloadProgress(status).map { Text($0, format: .percent.precision(.fractionLength(0))) } ?? Text(verbatim: ""))
        .accessibilityAddTraits(status == .finished ? .isSelected : [])
        .confirmationDialog(String(localized: "Download"), isPresented: self.$asksAboutDownload) {
            DownloadMenuItems(video: self.video) { self.choosesDownloadQuality = true }
        }
    }
}

// MARK: - WatchActionSymbol

/// One action's symbol on its share of the glass, all of which takes the touch.
private struct WatchActionSymbol: View {
    let systemImage: String
    var isOn = false
    /// An equal share of glass that fills the width, and not a share of its own width.
    var fills = false

    @ScaledMetric(relativeTo: .title3) private var scaledHeight = WatchActions.height

    var body: some View {
        Image(systemName: self.systemImage)
            .font(.title3.weight(.medium))
            .foregroundStyle(self.isOn ? AnyShapeStyle(PackageResourceLookup.brandAccent) : AnyShapeStyle(.primary))
            .contentTransition(.symbolEffect(.replace))
            // Seven symbols at a finger's 44 points each are wider than the narrowest screen
            // (320 points, a small iPhone zoomed in): there each gives up a few points.
            .frame(
                minWidth: 32,
                maxWidth: self.fills ? .infinity : WatchActions.cell,
                minHeight: max(WatchActions.height, self.scaledHeight)
            )
            .contentShape(.rect)
    }
}

// MARK: - AddToPlaylistSheet

/// The account's playlists, each checked if it holds the video; a tap adds the video to one or
/// takes it out.
struct AddToPlaylistSheet: View {
    @Environment(\.dismiss) private var dismiss

    let video: YouTubeVideo

    @State private var membership = YouTubePlaylistMembership()
    /// Playlists whose change is on its way to YouTube.
    @State private var changing: Set<String> = []

    var body: some View {
        NavigationStack {
            List(self.membership.options ?? []) { playlist in
                Button {
                    Task {
                        self.changing.insert(playlist.id)
                        await self.membership.toggle(playlist, for: self.video)
                        self.changing.remove(playlist.id)
                    }
                } label: {
                    HStack(spacing: 12) {
                        RemoteImage(url: playlist.thumbnailURL, targetSize: CGSize(width: 64, height: 36))
                            .frame(width: 64, height: 36)
                            .clipShape(.rect(cornerRadius: 6))
                        VStack(alignment: .leading, spacing: 2) {
                            Text(playlist.title)
                                .lineLimit(1)
                            if let subtitle = playlist.subtitle, !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        Spacer(minLength: 8)
                        if self.changing.contains(playlist.id) {
                            ProgressView()
                        } else if playlist.isSelected {
                            Image(systemName: "checkmark")
                                .fontWeight(.semibold)
                                .foregroundStyle(.tint)
                        }
                    }
                    .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .disabled(self.changing.contains(playlist.id))
                .accessibilityAddTraits(playlist.isSelected ? .isSelected : [])
            }
            .overlay {
                if let playlists = self.membership.options {
                    if playlists.isEmpty {
                        ContentUnavailableView(
                            String(localized: "No Playlists"),
                            systemImage: "list.and.film",
                            description: Text(String(localized: "Playlists you create or save appear here."))
                        )
                    }
                } else if self.membership.didFail {
                    ContentUnavailableView {
                        Label(String(localized: "Unable to load playlist"), systemImage: "exclamationmark.triangle")
                    } actions: {
                        Button(String(localized: "Retry Loading Playlists")) {
                            Task { await self.membership.load(for: self.video) }
                        }
                        .buttonStyle(.glassProminent)
                    }
                } else {
                    ProgressView()
                        .controlSize(.large)
                }
            }
            .navigationTitle(String(localized: "Add to Playlist"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(String(localized: "Done")) {
                        self.dismiss()
                    }
                }
            }
            .task {
                await self.membership.load(for: self.video)
            }
        }
    }
}
