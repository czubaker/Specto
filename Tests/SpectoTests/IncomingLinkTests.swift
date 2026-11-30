import Foundation
import Testing
@testable import Specto

// MARK: - IncomingLinkURLTests

/// The YouTube link shapes the Chrome extension hands over (ADR-0059).
struct IncomingLinkURLTests {
    private func parse(_ string: String) throws -> URLHandler.ParsedContent? {
        try URLHandler.parse(#require(URL(string: string)))
    }

    @Test(
        "YouTube video links parse as videos",
        arguments: [
            "https://www.youtube.com/shorts/dQw4w9WgXcQ",
            "https://youtube.com/shorts/dQw4w9WgXcQ?feature=share",
            "https://www.youtube.com/live/dQw4w9WgXcQ",
            "https://www.youtube.com/embed/dQw4w9WgXcQ",
            "https://m.youtube.com/watch?v=dQw4w9WgXcQ",
            "https://www.youtube.com/watch?v=dQw4w9WgXcQ&list=PLtest&index=3",
            "https://youtu.be/dQw4w9WgXcQ?si=share-token",
        ]
    )
    func videoLinks(link: String) throws {
        #expect(try self.parse(link) == .youtubeVideo(videoId: "dQw4w9WgXcQ"))
    }

    @Test(
        "Timestamps become a start time",
        arguments: [
            ("https://youtu.be/dQw4w9WgXcQ?t=90", 90.0),
            ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s", 90.0),
            ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1h2m3s", 3723.0),
            ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=45s", 45.0),
            ("https://www.youtube.com/watch?v=dQw4w9WgXcQ#t=2m", 120.0),
            ("https://www.youtube.com/embed/dQw4w9WgXcQ?start=30", 30.0),
        ]
    )
    func timestamps(link: String, seconds: Double) throws {
        #expect(try self.parse(link) == .youtubeVideo(videoId: "dQw4w9WgXcQ", startTime: seconds))
    }

    @Test(
        "Unreadable, zero or overflowing timestamps are dropped",
        arguments: ["0", "abc", "1m30", "30s1m", "-5", "", "9999999999999999h", "99999999999999999999", "2562047788015215h59m"]
    )
    func badTimestamps(raw: String) {
        #expect(URLHandler.seconds(fromTimestamp: raw) == nil)
    }

    @Test("YouTube playlist links parse as YouTube playlists")
    func youtubePlaylist() throws {
        #expect(try self.parse("https://www.youtube.com/playlist?list=PLtest123") == .youtubePlaylist(id: "PLtest123"))
    }

    @Test("Playlist and live stream embeds open the playlist and the channel")
    func embedsOfPlaylistsAndChannels() throws {
        #expect(try self.parse("https://www.youtube.com/embed/videoseries?list=PLtest123") == .youtubePlaylist(id: "PLtest123"))
        #expect(try self.parse("https://www.youtube.com/embed/live_stream?channel=UCtest123") == .youtubeChannel(id: "UCtest123"))
        #expect(try self.parse("https://www.youtube.com/embed/videoseries") == nil)
        #expect(try self.parse("https://www.youtube.com/embed/live_stream?channel=notachannel") == nil)
    }

    @Test("YouTube channel links parse as YouTube channels")
    func youtubeChannel() throws {
        #expect(try self.parse("https://www.youtube.com/channel/UCtest123/videos") == .youtubeChannel(id: "UCtest123"))
    }

    @Test(
        "YouTube pages Specto doesn't open stay unrecognized",
        arguments: [
            "https://www.youtube.com/",
            "https://www.youtube.com/shorts/",
            "https://www.youtube.com/live/",
            "https://www.youtube.com/@handle",
            "https://www.youtube.com/results?search_query=test",
            "https://www.youtube.com/playlist",
            "https://www.youtube.com/channel/notachannel",
            "https://www.youtube.com/watch/extra?v=dQw4w9WgXcQ",
        ]
    )
    func unrecognizedYouTubePages(link: String) throws {
        #expect(try self.parse(link) == nil)
    }

    @Test("specto://open opens the link it wraps")
    func wrappedLink() throws {
        let wrapped = "https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=10"
        let encoded = try #require(wrapped.addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        #expect(try self.parse("specto://open?url=\(encoded)") == .youtubeVideo(videoId: "dQw4w9WgXcQ", startTime: 10))

        let music = try #require("https://music.youtube.com/playlist?list=PLmix".addingPercentEncoding(withAllowedCharacters: .alphanumerics))
        #expect(try self.parse("specto://open?url=\(music)") == .playlist(id: "PLmix"))
    }

    @Test(
        "specto://open ignores links that aren't YouTube web links",
        arguments: [
            "specto://open",
            "specto://open?url=",
            "specto://open?url=specto%3A%2F%2Fplay%3Fv%3Dabc",
            "specto://open?url=https%3A%2F%2Fexample.com%2Fwatch%3Fv%3Dabc",
            "specto://open?url=file%3A%2F%2F%2Fetc%2Fhosts",
        ]
    )
    func wrappedLinkRejected(link: String) throws {
        #expect(try self.parse(link) == nil)
    }
}

// MARK: - IncomingLinkActionTests

struct IncomingLinkActionTests {
    @Test("Both sides shown: each link opens on its own side")
    func bothSides() {
        let mode = AppMode.both
        #expect(IncomingLinkAction.action(for: .song(videoId: "s"), appMode: mode) == .playSong(videoId: "s"))
        #expect(
            IncomingLinkAction.action(for: .youtubeVideo(videoId: "v", startTime: 5), appMode: mode)
                == .watchVideo(videoId: "v", startTime: 5)
        )
        #expect(IncomingLinkAction.action(for: .playlist(id: "PL"), appMode: mode) == .openMusicPage(.playlist(id: "PL")))
        #expect(IncomingLinkAction.action(for: .album(id: "MPREb"), appMode: mode) == .openMusicPage(.album(id: "MPREb")))
        #expect(IncomingLinkAction.action(for: .artist(id: "UCa"), appMode: mode) == .openMusicPage(.artist(id: "UCa")))
        #expect(
            IncomingLinkAction.action(for: .youtubePlaylist(id: "PL"), appMode: mode)
                == .openYouTubePage(.playlist(playlistId: "PL"))
        )
        #expect(
            IncomingLinkAction.action(for: .youtubeChannel(id: "UCc"), appMode: mode)
                == .openYouTubePage(.channel(channelId: "UCc"))
        )
    }

    @Test("YouTube Music Only opens YouTube links on the music side")
    func musicOnly() {
        let mode = AppMode.musicOnly
        #expect(IncomingLinkAction.action(for: .youtubeVideo(videoId: "v", startTime: 5), appMode: mode) == .playSong(videoId: "v"))
        #expect(IncomingLinkAction.action(for: .youtubePlaylist(id: "PL"), appMode: mode) == .openMusicPage(.playlist(id: "PL")))
        #expect(IncomingLinkAction.action(for: .youtubeChannel(id: "UCc"), appMode: mode) == .openMusicPage(.artist(id: "UCc")))
    }

    @Test("YouTube Only opens music links on the YouTube side where it can")
    func youtubeOnly() {
        let mode = AppMode.youtubeOnly
        #expect(
            IncomingLinkAction.action(for: .song(videoId: "s"), appMode: mode)
                == .watchVideo(videoId: "s", startTime: nil)
        )
        #expect(
            IncomingLinkAction.action(for: .playlist(id: "PL"), appMode: mode)
                == .openYouTubePage(.playlist(playlistId: "PL"))
        )
        #expect(
            IncomingLinkAction.action(for: .album(id: "OLAK5uy_x"), appMode: mode)
                == .openYouTubePage(.playlist(playlistId: "OLAK5uy_x"))
        )
        #expect(IncomingLinkAction.action(for: .album(id: "MPREb_x"), appMode: mode) == nil)
        #expect(
            IncomingLinkAction.action(for: .artist(id: "UCa"), appMode: mode)
                == .openYouTubePage(.channel(channelId: "UCa"))
        )
        #expect(IncomingLinkAction.action(for: .artist(id: "MPLAUCa"), appMode: mode) == nil)
    }

    @Test("The same page isn't stacked on itself")
    func noDuplicatePush() {
        let video = YouTubeVideo(videoId: "v", title: "Placeholder")
        let sameVideo = YouTubeVideo(videoId: "v", title: "Loaded title")
        let watch = YouTubeRoute.watch(video)

        #expect(IncomingLinkNavigator.route(watch, toPushOnto: []) == watch)
        #expect(IncomingLinkNavigator.route(.watch(sameVideo), toPushOnto: [watch]) == nil)
        #expect(IncomingLinkNavigator.route(.playlist(playlistId: "PL"), toPushOnto: [watch]) == .playlist(playlistId: "PL"))
        #expect(IncomingLinkNavigator.route(.playlist(playlistId: "PL"), toPushOnto: [.playlist(playlistId: "PL")]) == nil)
        // Only the page on top counts: going back to it is the user's call.
        #expect(IncomingLinkNavigator.route(watch, toPushOnto: [watch, .channel(channelId: "UC")]) == watch)
    }

    @Test("A request is handed over once")
    @MainActor
    func requestTakenOnce() {
        let navigator = IncomingLinkNavigator()
        navigator.open(.album(id: "MPREb"))
        #expect(navigator.takeMusicPage() == .album(id: "MPREb"))
        #expect(navigator.takeMusicPage() == nil)

        navigator.open(.channel(channelId: "UC"))
        #expect(navigator.takeYouTubeRoute() == .channel(channelId: "UC"))
        #expect(navigator.takeYouTubeRoute() == nil)
    }
}
