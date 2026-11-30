import Foundation
import Observation

// MARK: - IncomingLinkAction

/// What Specto does with a link it was handed: a `specto://` link, or a
/// YouTube or YouTube Music link from the Chrome extension (ADR-0059).
enum IncomingLinkAction: Equatable {
    /// Plays a song with its radio.
    case playSong(videoId: String)
    /// Opens a video's watch page, from `startTime` seconds when given.
    case watchVideo(videoId: String, startTime: Double?)
    /// Opens a playlist, album or artist page on the music side.
    case openMusicPage(MusicLinkPage)
    /// Opens a playlist or channel page on the YouTube side.
    case openYouTubePage(YouTubeRoute)

    /// The action for `content`. A mode that shows one side opens a link to
    /// the other side there where it can: a YouTube video plays as a song in
    /// YouTube Music Only, a song as a video in YouTube Only. Nil when the
    /// shown side has no page for it (an `MPRE` album in YouTube Only).
    static func action(for content: URLHandler.ParsedContent, appMode: AppMode) -> IncomingLinkAction? {
        switch content {
        case let .song(videoId):
            return appMode.showsMusic
                ? .playSong(videoId: videoId)
                : .watchVideo(videoId: videoId, startTime: nil)

        case let .youtubeVideo(videoId, startTime):
            return appMode.showsYouTube
                ? .watchVideo(videoId: videoId, startTime: startTime)
                : .playSong(videoId: videoId)

        case let .playlist(id):
            return appMode.showsMusic
                ? .openMusicPage(.playlist(id: id))
                : .openYouTubePage(.playlist(playlistId: id))

        case let .album(id):
            if appMode.showsMusic {
                return .openMusicPage(.album(id: id))
            }
            // An album's OLAK playlist plays on YouTube too; its MPRE browse ID doesn't.
            return id.hasPrefix("OLAK") ? .openYouTubePage(.playlist(playlistId: id)) : nil

        case let .artist(id):
            if appMode.showsMusic {
                return .openMusicPage(.artist(id: id))
            }
            return Artist.isChannelId(id) ? .openYouTubePage(.channel(channelId: id)) : nil

        case let .youtubePlaylist(id):
            return appMode.showsYouTube
                ? .openYouTubePage(.playlist(playlistId: id))
                : .openMusicPage(.playlist(id: id))

        case let .youtubeChannel(id):
            return appMode.showsYouTube
                ? .openYouTubePage(.channel(channelId: id))
                : .openMusicPage(.artist(id: id))
        }
    }
}

// MARK: - MusicLinkPage

/// A music page a link opens, pushed onto the music section on screen.
enum MusicLinkPage: Equatable {
    case playlist(id: String)
    case album(id: String)
    case artist(id: String)
}

// MARK: - IncomingLinkNavigator

/// Hands the pages links open to the navigation stacks on screen: the music
/// section's (through the window's player bar host, which knows it) and the
/// YouTube store's (through the main window). A request waits until a stack
/// takes it, so a link that switches sources or reopens the window still
/// lands once the stack is there.
@MainActor
@Observable
final class IncomingLinkNavigator {
    static let shared = IncomingLinkNavigator()

    /// One request; a new one differs from the last even for the same page.
    struct Request<Page: Equatable>: Equatable {
        let id = UUID()
        let page: Page
    }

    private(set) var musicRequest: Request<MusicLinkPage>?
    private(set) var youtubeRequest: Request<YouTubeRoute>?

    func open(_ page: MusicLinkPage) {
        self.musicRequest = Request(page: page)
    }

    func open(_ route: YouTubeRoute) {
        self.youtubeRequest = Request(page: route)
    }

    /// The music page waiting to open, which this hands over only once.
    func takeMusicPage() -> MusicLinkPage? {
        guard let page = self.musicRequest?.page else { return nil }
        self.musicRequest = nil
        return page
    }

    /// The YouTube page waiting to open, which this hands over only once.
    func takeYouTubeRoute() -> YouTubeRoute? {
        guard let route = self.youtubeRequest?.page else { return nil }
        self.youtubeRequest = nil
        return route
    }

    /// The route to push onto `path` for `route`: nil when the page on top
    /// already shows it (the same link opened twice), so it isn't stacked
    /// on itself.
    nonisolated static func route(_ route: YouTubeRoute, toPushOnto path: [YouTubeRoute]) -> YouTubeRoute? {
        guard let top = path.last else { return route }
        if let videoId = route.watchVideoId {
            return top.watchVideoId == videoId ? nil : route
        }
        return top == route ? nil : route
    }

    /// Pushes `page` onto the music stack `navigation` reaches. Albums and
    /// playlists both open as a `Playlist` page, which tells them apart by
    /// ID. The pages load their titles; these placeholders show until then.
    static func open(_ page: MusicLinkPage, with navigation: PlayerBarNavigationAction) {
        switch page {
        case let .playlist(id):
            navigation.openAlbum?(Self.playlist(id: id, title: String(localized: "Playlist")))
        case let .album(id):
            navigation.openAlbum?(Self.playlist(id: id, title: String(localized: "Album")))
        case let .artist(id):
            navigation.openArtist?(Artist(id: id, name: String(localized: "Artist")))
        }
    }

    private static func playlist(id: String, title: String) -> Playlist {
        Playlist(id: id, title: title, description: nil, thumbnailURL: nil, trackCount: nil)
    }
}
