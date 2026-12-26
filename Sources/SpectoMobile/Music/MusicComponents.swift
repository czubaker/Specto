import SwiftUI

// MARK: - SongRow

/// A song in a list: its cover, title, artists and length. A tap plays it.
struct SongRow: View {
    @Environment(YouTubePlayerService.self) private var player

    let song: Song
    /// The song's number in an album, shown in place of the cover.
    var number: Int?
    /// The song's place in a chart, shown before the cover.
    var rank: Int?
    let play: () -> Void

    var body: some View {
        let isCurrent = self.player.currentVideo?.videoId == self.song.videoId
        Button(action: self.play) {
            HStack(spacing: 12) {
                if let number = self.number ?? self.rank {
                    Text(verbatim: "\(number)")
                        .font(.subheadline)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .frame(width: 28)
                }
                if self.number == nil {
                    RemoteImage(url: self.song.thumbnailURL, targetSize: CGSize(width: 48, height: 48))
                        .frame(width: 48, height: 48)
                        .clipShape(.rect(cornerRadius: 6))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.song.title)
                        .font(.body)
                        .foregroundStyle(isCurrent ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                        .lineLimit(1)
                    if !self.song.artistsDisplay.isEmpty {
                        Text(self.song.artistsDisplay)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if isCurrent {
                    Image(systemName: "waveform")
                        .symbolEffect(.variableColor.iterative, isActive: self.player.isPlaying)
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                } else if self.song.duration != nil {
                    Text(self.song.durationDisplay)
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            .contentShape(.rect)
            .opacity(self.song.isPlayable ? 1 : 0.45)
        }
        .buttonStyle(.pressableRow)
        .disabled(!self.song.isPlayable)
        .songMenu(self.song)
        .accessibilityAddTraits(isCurrent ? .isSelected : [])
    }
}

// MARK: - MusicCard

/// An album, playlist or artist as a card: the cover (round for an artist) over its name.
struct MusicCard: View {
    let title: String
    let subtitle: String?
    let imageURL: URL?
    var isRound = false
    var size: CGFloat = 150
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            VStack(alignment: self.isRound ? .center : .leading, spacing: 6) {
                RemoteImage(url: self.imageURL, targetSize: CGSize(width: self.size, height: self.size))
                    .frame(width: self.size, height: self.size)
                    .clipShape(self.isRound ? AnyShape(.circle) : AnyShape(.rect(cornerRadius: 10)))
                Text(self.title)
                    .font(.subheadline.weight(.medium))
                    .lineLimit(2)
                    .multilineTextAlignment(self.isRound ? .center : .leading)
                if let subtitle = self.subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(width: self.size, alignment: self.isRound ? .center : .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.pressable)
    }
}

// MARK: - MusicItemCard

/// Whatever a YouTube Music shelf holds: a song plays, anything else opens its page.
struct MusicItemCard: View {
    @Environment(AppServices.self) private var services
    @Environment(AppRouter.self) private var router
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let item: HomeSectionItem

    var body: some View {
        switch self.item {
        case let .song(song):
            MusicCard(title: song.title, subtitle: song.artistsDisplay, imageURL: song.thumbnailURL) {
                // A song of a shelf plays, and then a radio from it, as on the Mac: the shelf is
                // a row of suggestions, not a list to play through.
                MusicPlayback.startRadio(from: song, client: self.services.musicClient, player: self.player, auth: self.authService)
            }
            .songMenu(song)
        case let .album(album):
            // On its artist's own page an album names no artist: its year stands there.
            let byline = album.artistsDisplay.isEmpty ? album.year : album.artistsDisplay
            MusicCard(title: album.title, subtitle: byline, imageURL: album.thumbnailURL) {
                self.router.open(.musicPlaylist(id: album.id, title: album.title))
            }
            .contextMenu {
                AlbumMenuItems(album: album)
            }
        case let .playlist(playlist):
            if let mood = playlist.resolvedMoodCategoryEndpoint {
                // The parser keeps a mood's color where a playlist has its description.
                MoodCard(title: playlist.title, color: playlist.description.flatMap(Color.init(hex:))) {
                    self.router.open(.musicMood(browseId: mood.browseId, params: mood.params, title: playlist.title))
                }
            } else {
                MusicCard(title: playlist.title, subtitle: playlist.author?.name, imageURL: playlist.thumbnailURL) {
                    self.router.open(.musicPlaylist(id: playlist.id, title: playlist.title))
                }
                .contextMenu {
                    PlaylistMenuItems(playlist: playlist)
                }
            }
        case let .artist(artist):
            MusicCard(title: artist.name, subtitle: artist.subtitle, imageURL: artist.thumbnailURL, isRound: true) {
                self.router.open(.musicArtist(id: artist.id, name: artist.name))
            }
            .contextMenu {
                ArtistMenuItems(artist: artist)
            }
        }
    }
}

// MARK: - MoodCard

/// A mood or genre: its name on glass, with YouTube Music's color for it down the leading edge.
struct MoodCard: View {
    let title: String
    let color: Color?
    let action: () -> Void

    var body: some View {
        Button(action: self.action) {
            HStack(spacing: 10) {
                Capsule()
                    .fill(self.color ?? PackageResourceLookup.brandAccent)
                    .frame(width: 4, height: 26)
                    .accessibilityHidden(true)
                Text(self.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 12)
            .frame(width: 170, height: 54)
            .glassEffect(.regular.interactive(), in: .rect(cornerRadius: 14))
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - MusicShelf

/// A titled row of cards that scrolls sideways.
struct MusicShelf<Content: View>: View {
    let title: String
    /// Opens the whole of what the shelf shows the start of, where YouTube Music has that page.
    var seeAll: (() -> Void)?
    @ViewBuilder let content: () -> Content

    /// The side of a card's cover (`MusicCard.size`).
    private static var leastHeight: CGFloat {
        150
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            MusicSectionTitle(title: self.title, seeAll: self.seeAll)
                .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    self.content()
                }
                // A cover's height at the least. The row is as high as the cards it has made,
                // and a shelf reached by a fast flick had made none: it stood there with no
                // height, so none of its cards were on screen to be made, and it stayed empty.
                .frame(minHeight: Self.leastHeight, alignment: .top)
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }
}

// MARK: - MusicSectionTitle

/// A section's name, with "See all" at its end where there is more than the section shows.
struct MusicSectionTitle: View {
    let title: String
    var seeAll: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(self.title)
                .font(.title3.weight(.semibold))
            Spacer(minLength: 0)
            if let seeAll = self.seeAll {
                Button(action: seeAll) {
                    Text(String(localized: "See all"))
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(.tint)
                        // A finger's worth to tap, in a line no higher than its title.
                        .padding(.vertical, 12)
                        .padding(.leading, 12)
                        .contentShape(.rect)
                        .padding(.vertical, -12)
                }
                .buttonStyle(.pressable)
            }
        }
    }
}

// MARK: - PagingFooter

/// The end of a list that has more pages: a spinner that asks for the next one when it comes into
/// sight, and, once a page failed, a button in its place, so the list goes on where it stopped.
struct PagingFooter<Page: Equatable>: View {
    /// What tells the next page from the one before it, its token as a rule. The spinner asks once
    /// for each: a page with nothing new on it still leads to the next.
    let page: Page
    @Binding var hasFailed: Bool
    let load: () async -> Void

    var body: some View {
        if self.hasFailed {
            Button(String(localized: "Load More")) {
                // The spinner comes back, and asks.
                self.hasFailed = false
            }
            .buttonStyle(.glass)
            .frame(maxWidth: .infinity)
        } else {
            ProgressView()
                .frame(maxWidth: .infinity)
                .task(id: self.page) {
                    await self.load()
                }
        }
    }
}

// MARK: - MusicLayout

/// The margins of a music page.
enum MusicLayout {
    /// How far a page's rows stand from the screen's sides.
    static let margin: CGFloat = 16
    /// How far the centered text of a page's header stands from them.
    static let headerMargin: CGFloat = 24
    /// What brings a header's buttons out from the text's margin to the rows': the buttons are
    /// as wide as the page, and stand over rows.
    static let headerButtonOutset = margin - headerMargin
}

// MARK: - MusicPlayButtons

/// Play and Shuffle side by side, under a list's header: the songs in their order, or mixed.
struct MusicPlayButtons: View {
    @Environment(YouTubePlayerService.self) private var player
    @Environment(AuthService.self) private var authService

    let songs: [Song]

    var body: some View {
        HStack(spacing: 12) {
            Button {
                MusicPlayback.play(self.songs, at: 0, player: self.player, auth: self.authService)
            } label: {
                Label(String(localized: "Play"), systemImage: "play.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glassProminent)
            Button {
                MusicPlayback.shuffle(self.songs, player: self.player, auth: self.authService)
            } label: {
                Label(String(localized: "Shuffle"), systemImage: "shuffle")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.glass)
        }
        .font(.headline)
        .controlSize(.large)
    }
}

// MARK: - ModeToolbarItem

/// The switch between YouTube and YouTube Music, at the top of every first-level screen: the
/// switch's two arrows (`AppSource.switchSymbol`), as on the Mac and the iPad, beside the name of
/// the one on screen; a tap goes to the other. In a window with the Mac's player bar, every page
/// has the Mac's source button instead (`iPadWindowToolbar`).
struct ModeToolbarItem: ToolbarContent {
    @Environment(AppRouter.self) private var router

    @State private var settings = SettingsManager.shared
    @State private var playerBarPlace = PlayerBarPlace.shared

    var body: some ToolbarContent {
        if !self.playerBarPlace.hasPlayerBar {
            self.item
        }
    }

    private var item: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button {
                let showsMusic = !self.settings.showsMusic
                WindowDissolve.over {
                    self.settings.showsMusic = showsMusic
                    self.router.selectedTab = showsMusic ? .musicHome : .home
                }
            } label: {
                // A symbol and a text side by side, not a `Label`: in a bar a label came out
                // as the symbol alone, pushed into a corner of the glass (seen on an iPhone,
                // 2026-12-10), whatever style it asked for.
                HStack(spacing: 6) {
                    Image(systemName: AppSource.switchSymbol)
                    Text(self.settings.showsMusic ? String(localized: "Music") : String(localized: "YouTube"))
                        .lineLimit(1)
                }
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize()
                .barControlGlass(isRound: false)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(self.settings.showsMusic ? String(localized: "Music") : String(localized: "YouTube"))
            .accessibilityHint(self.settings.showsMusic ? String(localized: "YouTube") : String(localized: "Music"))
        }
        // Drawn here, at the height of the account picture across the bar (`BarControl`).
        .sharedBackgroundVisibility(.hidden)
    }
}
