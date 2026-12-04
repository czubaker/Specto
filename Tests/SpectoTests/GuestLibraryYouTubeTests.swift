import Foundation
import Testing
@testable import Specto

/// The Guest's YouTube collections and watch history (ADR-0069).
@Suite(.tags(.service))
@MainActor
struct GuestLibraryYouTubeTests {
    private func makeLibrary(store: GuestLibraryStore = GuestLibraryStore(directory: nil)) -> GuestLibrary {
        GuestLibrary(store: store)
    }

    private func video(_ id: String, title: String? = nil) -> GuestVideo {
        GuestVideo(MockYouTubeClient.makeVideo(videoId: id, title: title ?? "Video \(id)"))
    }

    private func makeDirectory() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("GuestLibraryYouTubeTests-\(UUID().uuidString)", isDirectory: true)
    }

    // MARK: - Collections

    @Test("Likes are newest first, a dislike replaces a like, and none clears both")
    func ratings() {
        let library = self.makeLibrary()
        library.setYouTubeRating(.like, video: self.video("a"))
        library.setYouTubeRating(.like, video: self.video("b"))
        #expect(library.likedVideos.map(\.videoId) == ["b", "a"])
        #expect(library.likedVideos.first?.viewCountText == nil)

        library.setYouTubeRating(.dislike, video: self.video("a"))
        #expect(library.youTubeRating(videoId: "a") == .dislike)
        #expect(library.likedVideos.map(\.videoId) == ["b"])

        library.setYouTubeRating(.none, video: self.video("a"))
        #expect(library.youTubeRating(videoId: "a") == .none)
        #expect(library.snapshot.dislikedYouTubeVideoIds.isEmpty)
    }

    @Test("Watch Later keeps one copy of a video")
    func watchLater() {
        let library = self.makeLibrary()
        library.addToWatchLater(self.video("a"))
        library.addToWatchLater(self.video("b"))
        library.addToWatchLater(self.video("a"))

        #expect(library.watchLaterVideos.map(\.videoId) == ["b", "a"])
        #expect(library.isInWatchLater(videoId: "a"))
        #expect(library.removeFromWatchLater(videoId: "a"))
        #expect(!library.removeFromWatchLater(videoId: "a"))
        #expect(library.watchLaterVideos.map(\.videoId) == ["b"])
    }

    @Test("Subscribing again moves the channel to the top")
    func subscriptions() {
        let library = self.makeLibrary()
        let first = YouTubeChannel(channelId: "UC1", name: "One")
        library.subscribe(channel: first)
        library.subscribe(channel: YouTubeChannel(channelId: "UC2", name: "Two"))
        library.subscribe(channel: first)

        #expect(library.channels.map(\.channelId) == ["UC1", "UC2"])
        #expect(library.isSubscribed(channelId: "UC2"))
        #expect(library.unsubscribe(channelId: "UC2"))
        #expect(!library.isSubscribed(channelId: "UC2"))
    }

    @Test("Own playlists keep duplicates, remove the first occurrence, and survive the VL prefix")
    func ownPlaylists() throws {
        let library = self.makeLibrary()
        let id = library.createVideoPlaylist(title: "Later", videos: [self.video("a")])
        #expect(GuestPlaylistID.isLocal(id))

        #expect(library.addVideo(self.video("b"), toVideoPlaylist: "VL" + id))
        #expect(library.addVideo(self.video("a"), toVideoPlaylist: id))
        #expect(library.removeVideo(videoId: "a", fromVideoPlaylist: id))
        let playlist = try #require(library.videoPlaylist(id: id))
        #expect(playlist.entries.map(\.video.videoId) == ["b", "a"])
        #expect(!library.removeVideo(videoId: "missing", fromVideoPlaylist: id))

        #expect(library.deleteVideoPlaylist(id: "VL" + id))
        #expect(library.videoPlaylists.isEmpty)
        #expect(!library.addVideo(self.video("c"), toVideoPlaylist: id))
    }

    @Test("A saved playlist is stored once, without the VL prefix")
    func savedPlaylists() {
        let library = self.makeLibrary()
        let playlist = YouTubePlaylist(playlistId: "VLPLmock", title: "Mix", channelName: "Someone")
        library.saveVideoPlaylist(playlist)
        library.saveVideoPlaylist(playlist)

        #expect(library.savedVideoPlaylists.map(\.playlistId) == ["PLmock"])
        #expect(library.isSaved(videoPlaylistId: "VLPLmock"))
        #expect(library.isSaved(videoPlaylistId: "PLmock"))
        #expect(library.removeSavedVideoPlaylist(id: "VLPLmock"))
        #expect(library.savedVideoPlaylists.isEmpty)
    }

    @Test("Placeholders in every collection get the real title once it arrives")
    func placeholdersAreFilledIn() throws {
        let library = self.makeLibrary()
        let placeholder = GuestVideo.placeholder(videoId: "a")
        #expect(placeholder.isPlaceholder)
        library.setYouTubeRating(.like, video: placeholder)
        library.addToWatchLater(placeholder)
        let id = library.createVideoPlaylist(title: "Later", videos: [placeholder])

        library.fillInVideoMetadata(self.video("a", title: "Found"))

        #expect(library.likedVideos.first?.title == "Found")
        #expect(library.watchLaterVideos.first?.title == "Found")
        #expect(try #require(library.videoPlaylist(id: id)).entries.first?.video.title == "Found")
    }

    @Test("A link's stand-in title is a placeholder, filled in later in History too")
    func standInTitleIsPlaceholder() {
        let library = self.makeLibrary()
        let standIn = GuestVideo(YouTubeVideo(videoId: "a", title: YouTubePlayerService.linkPlaceholderTitle))
        #expect(standIn.isPlaceholder)
        library.recordWatch(standIn)
        library.updateWatchPosition(videoId: "a", position: 40, duration: 100)

        library.fillInVideoMetadata(self.video("a", title: "Found"))

        #expect(library.watchEntries.first?.video.title == "Found")
        #expect(library.watchEntries.first?.position == 40)
    }

    @Test("A watch takes metadata that arrives after it began, keeping its position")
    func watchMetadataUpdates() {
        let library = self.makeLibrary()
        library.recordWatch(GuestVideo(YouTubeVideo(videoId: "a", title: "Title only")))
        library.updateWatchPosition(videoId: "a", position: 50, duration: 100)

        library.updateWatchMetadata(.placeholder(videoId: "a"))
        #expect(library.watchEntries.first?.video.title == "Title only")

        library.updateWatchMetadata(self.video("a", title: "Full"))
        #expect(library.watchEntries.first?.video.title == "Full")
        #expect(library.watchEntries.first?.video.channelName == "Test Channel")
        #expect(library.watchEntries.first?.position == 50)
    }

    @Test("Hints drop the oldest past their limit")
    func hintCacheDropsOldest() {
        var cache = GuestHintCache<Int>(limit: 2)
        cache.remember(1, id: "a")
        cache.remember(2, id: "b")
        cache.remember(20, id: "b")
        cache.remember(3, id: "c")

        #expect(cache["a"] == nil)
        #expect(cache["b"] == 20)
        #expect(cache["c"] == 3)
    }

    // MARK: - Watch history

    @Test("Watching again moves the video to the top and keeps where it stopped")
    func rewatchKeepsPosition() {
        let library = self.makeLibrary()
        library.recordWatch(self.video("a"))
        library.updateWatchPosition(videoId: "a", position: 120.4, duration: 600)
        library.recordWatch(self.video("b"))
        library.recordWatch(self.video("a"))

        #expect(library.watchEntries.map(\.video.videoId) == ["a", "b"])
        #expect(library.watchEntries.first?.position == 120)
        #expect(library.watchedPercent(videoId: "a") == 20)
        #expect(library.watchedPercent(videoId: "b") == nil)
        library.addToWatchLater(self.video("b"))
        library.addToWatchLater(self.video("a"))
        #expect(library.watchLaterVideos.map(\.watchedPercent) == [20, nil])
    }

    @Test("Playback resumes only when the video was left partway")
    func resumeMargins() {
        let library = self.makeLibrary()
        for id in ["start", "middle", "end", "unknown-length"] {
            library.recordWatch(self.video(id))
        }
        library.updateWatchPosition(videoId: "start", position: 20, duration: 600)
        library.updateWatchPosition(videoId: "middle", position: 300, duration: 600)
        library.updateWatchPosition(videoId: "end", position: 590, duration: 600)
        library.updateWatchPosition(videoId: "unknown-length", position: 90, duration: nil)

        #expect(library.resumePosition(videoId: "start") == nil)
        #expect(library.resumePosition(videoId: "middle") == 300)
        #expect(library.resumePosition(videoId: "end") == nil)
        #expect(library.resumePosition(videoId: "unknown-length") == 90)
        #expect(library.resumePosition(videoId: "never-watched") == nil)
    }

    @Test("Positions stay in memory until they are saved")
    func positionsAreSavedOnRequest() {
        let directory = self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let library = self.makeLibrary(store: GuestLibraryStore(directory: directory, saveDelay: .seconds(60)))
        library.recordWatch(self.video("a"))
        library.flush()

        library.updateWatchPosition(videoId: "a", position: 200, duration: 600)
        let beforeSave = GuestLibrary(store: GuestLibraryStore(directory: directory))
        #expect(beforeSave.watchEntries.first?.position == 0)

        library.saveWatchPositions()
        library.flush()
        let afterSave = GuestLibrary(store: GuestLibraryStore(directory: directory))
        #expect(afterSave.watchEntries.first?.position == 200)
        #expect(afterSave.watchEntries.first?.duration == 600)
    }

    @Test("Watches are removed one video at a time or all at once")
    func removeAndClear() {
        let library = self.makeLibrary()
        library.recordWatch(self.video("a"))
        library.recordWatch(self.video("b"))

        #expect(library.removeWatchEntries(videoId: "a"))
        #expect(!library.removeWatchEntries(videoId: "a"))
        #expect(library.watchEntries.map(\.video.videoId) == ["b"])

        library.clearWatchHistory()
        #expect(library.watchEntries.isEmpty)
    }

    // MARK: - Files

    @Test("A version 1 file loads, and saving it moves it to version 2")
    func versionOneFileUpgrades() throws {
        let directory = self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let libraryURL = directory.appendingPathComponent("library.json")
        let historyURL = directory.appendingPathComponent("history.json")
        try Data(#"{"version":1,"likedSongs":[],"dislikedVideoIds":["old"],"playlists":[]}"#.utf8).write(to: libraryURL)
        try Data(#"{"version":1,"entries":[]}"#.utf8).write(to: historyURL)

        let library = self.makeLibrary(store: GuestLibraryStore(directory: directory, saveDelay: .seconds(60)))
        #expect(library.canChangeLibrary)
        #expect(library.canChangeHistory)
        #expect(library.snapshot.dislikedVideoIds == ["old"])
        #expect(library.likedVideos.isEmpty)

        library.setYouTubeRating(.like, video: self.video("a"))
        library.recordWatch(self.video("b"))
        library.flush()

        let savedLibrary = try JSONDecoder.guestLibrary.decode(
            GuestLibrarySnapshot.self,
            from: Data(contentsOf: libraryURL)
        )
        let savedHistory = try JSONDecoder.guestLibrary.decode(
            GuestHistorySnapshot.self,
            from: Data(contentsOf: historyURL)
        )
        #expect(savedLibrary.version == 2)
        #expect(savedLibrary.dislikedVideoIds == ["old"])
        #expect(savedLibrary.likedVideos.map(\.video.videoId) == ["a"])
        #expect(savedHistory.version == 2)
        #expect(savedHistory.videoEntries.map(\.video.videoId) == ["b"])
    }

    @Test("A read-only library refuses YouTube changes instead of keeping them in memory")
    func readOnlyLibraryRefusesChanges() throws {
        let directory = self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let damaged = Data("not json".utf8)
        try damaged.write(to: directory.appendingPathComponent("library.json"))
        try damaged.write(to: directory.appendingPathComponent("history.json"))

        let library = self.makeLibrary(store: GuestLibraryStore(directory: directory))
        library.setYouTubeRating(.like, video: self.video("a"))
        library.addToWatchLater(self.video("a"))
        library.subscribe(channel: YouTubeChannel(channelId: "UC1", name: "One"))
        library.recordWatch(self.video("a"))

        #expect(library.likedVideos.isEmpty)
        #expect(library.watchLaterVideos.isEmpty)
        #expect(library.channels.isEmpty)
        #expect(library.watchEntries.isEmpty)
        library.flush()
        #expect(try Data(contentsOf: directory.appendingPathComponent("library.json")) == damaged)
        #expect(try Data(contentsOf: directory.appendingPathComponent("history.json")) == damaged)
    }
}
