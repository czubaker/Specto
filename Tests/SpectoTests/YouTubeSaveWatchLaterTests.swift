import Foundation
import Testing
@testable import Specto

// MARK: - YouTubeSaveOptionsTests

@Suite("YouTubeSaveOptions", .tags(.model))
struct YouTubeSaveOptionsTests {
    private func option(_ id: String, title: String? = nil, selected: Bool = false) -> AddToPlaylistOption {
        AddToPlaylistOption(playlistId: id, title: title ?? id, subtitle: nil, thumbnailURL: nil, isSelected: selected, privacyStatus: nil)
    }

    @Test("Watch Later is taken out of the playlists wherever YouTube lists it, by its ID")
    func splitsWatchLaterOff() {
        let menu = AddToPlaylistMenu(
            title: nil,
            options: [
                self.option("PLa"),
                self.option("WL", title: "Watch later", selected: true),
                self.option("PLmine", title: "Watch Later"),
                self.option("VLWL", title: "Watch later"),
            ],
            canCreatePlaylist: false
        )

        let options = YouTubeSaveOptions(menu)

        #expect(options.isInWatchLater == true)
        // A playlist of the user's own that happens to be called Watch Later stays.
        #expect(options.playlists.map(\.playlistId) == ["PLa", "PLmine"])
    }

    @Test("A dialog without Watch Later doesn't say whether the video is in it")
    func missingWatchLaterIsUnknown() {
        let menu = AddToPlaylistMenu(title: nil, options: [self.option("PLa", selected: true)], canCreatePlaylist: false)

        let options = YouTubeSaveOptions(menu)

        #expect(options.isInWatchLater == nil)
        #expect(options.playlists.map(\.playlistId) == ["PLa"])
    }
}

// MARK: - YouTubeSaveWatchLaterTests

/// Watch Later as the first entry of every Save to Playlist list, sharing the
/// player bar button's state for the video playing.
@Suite("Watch Later in Save to Playlist", .serialized, .tags(.viewModel))
@MainActor
struct YouTubeSaveWatchLaterTests {
    private let video = MockYouTubeClient.makeVideo(videoId: "test-video")

    private func option(_ id: String, title: String? = nil, selected: Bool = false) -> AddToPlaylistOption {
        AddToPlaylistOption(playlistId: id, title: title ?? id, subtitle: nil, thumbnailURL: nil, isSelected: selected, privacyStatus: nil)
    }

    private func makePlayer(client: MockYouTubeClient, playing videoId: String? = nil) -> YouTubePlayerService {
        let player = YouTubePlayerService(
            playbackController: MockYouTubeWatchPlaybackController(),
            leaveVideoBehavior: { .stop }
        )
        player.youtubeClient = client
        if let videoId {
            player.play(video: MockYouTubeClient.makeVideo(videoId: videoId))
        }
        return player
    }

    /// YouTube's Save dialog with Watch Later in the middle and holding the video.
    private func clientWithWatchLater(selected: Bool) -> MockYouTubeClient {
        let client = MockYouTubeClient()
        client.addToPlaylistMenu = AddToPlaylistMenu(
            title: nil,
            options: [
                self.option("PLa", selected: true),
                self.option("WL", title: "Watch later", selected: selected),
                self.option("PLb"),
            ],
            canCreatePlaylist: false
        )
        return client
    }

    @Test("Watch Later comes first, once, checked when the video is in it")
    func watchLaterFirstOnce() async {
        let client = self.clientWithWatchLater(selected: true)
        let player = self.makePlayer(client: client, playing: "other-video")
        let membership = YouTubePlaylistMembership(actions: YouTubeVideoActions(client: client))

        await membership.load(for: self.video, player: player)
        let entries = membership.entries(for: self.video, player: player)

        #expect(entries.map(\.id) == ["WL", "PLa", "PLb"])
        #expect(entries.first?.target == .watchLater)
        #expect(entries.first?.title == String(localized: "Watch Later"))
        #expect(entries.map(\.isChecked) == [true, true, false])
        #expect(entries.first?.systemImage == "checkmark.circle.fill")
        #expect(entries.last?.systemImage == "list.and.film")
    }

    @Test("Unchecked, Watch Later shows its clock; a list that leaves it out still offers it")
    func uncheckedAndMissingWatchLater() async {
        let client = self.clientWithWatchLater(selected: false)
        let membership = YouTubePlaylistMembership(actions: YouTubeVideoActions(client: client))

        await membership.load(for: self.video)
        #expect(membership.entries(for: self.video, player: nil).first == .watchLater(isChecked: false))
        #expect(membership.entries(for: self.video, player: nil).first?.systemImage == "clock")

        client.addToPlaylistMenu = AddToPlaylistMenu(title: nil, options: [self.option("PLa")], canCreatePlaylist: false)
        await membership.load(for: self.video)
        #expect(membership.entries(for: self.video, player: nil).map(\.id) == ["WL", "PLa"])
        #expect(membership.entries(for: self.video, player: nil).first?.isChecked == false)
    }

    @Test("Before the playlists load, the video playing already has Watch Later; another video has nothing")
    func beforeLoad() {
        let client = self.clientWithWatchLater(selected: false)
        let player = self.makePlayer(client: client, playing: "test-video")
        let membership = YouTubePlaylistMembership(actions: YouTubeVideoActions(client: client))

        #expect(membership.entries(for: self.video, player: player) == [.watchLater(isChecked: false)])
        #expect(membership.entries(for: MockYouTubeClient.makeVideo(videoId: "other-video"), player: player).isEmpty)
    }

    @Test("For the video playing, the entry and the player's Watch Later button share one state")
    func playingVideoSharesThePlayersState() async {
        let client = self.clientWithWatchLater(selected: true)
        let player = self.makePlayer(client: client, playing: "test-video")
        let actions = YouTubeVideoActions(client: client)
        let membership = YouTubePlaylistMembership(actions: actions)
        // A Google account's player starts from "not in Watch Later".
        #expect(!player.isInWatchLater)

        // The list tells the player the video was already there.
        await membership.load(for: self.video, player: player)
        #expect(player.isInWatchLater)
        #expect(membership.entries(for: self.video, player: player).first?.isChecked == true)

        // Picking the entry goes through the player, like its button.
        if let watchLater = membership.entries(for: self.video, player: player).first {
            await membership.pick(watchLater, for: self.video, player: player)
        }
        #expect(client.watchLaterRemovals == ["test-video"])
        #expect(client.playlistRemovals.isEmpty)
        #expect(!player.isInWatchLater)
        #expect(membership.entries(for: self.video, player: player).first?.isChecked == false)
        // Reported like any entry: a toast, and the Watch Later page drops the card.
        #expect(actions.toast?.isError == false)
        #expect(actions.lastPlaylistRemoval?.playlistId == "WL")
        #expect(actions.lastPlaylistRemoval?.videoId == "test-video")

        // And the button's toggle shows in the entry; the button itself
        // stays quiet, as before.
        let toastBeforeButton = actions.toast?.id
        await player.toggleWatchLater()
        #expect(client.watchLaterAdds == ["test-video"])
        #expect(membership.entries(for: self.video, player: player).first?.isChecked == true)
        #expect(actions.toast?.id == toastBeforeButton)
    }

    @Test("A refused edit for the video playing keeps the player's checkmark and reports it")
    func playingVideoFailedEdit() async {
        let client = self.clientWithWatchLater(selected: false)
        let player = self.makePlayer(client: client, playing: "test-video")
        let actions = YouTubeVideoActions(client: client)
        let membership = YouTubePlaylistMembership(actions: actions)
        await membership.load(for: self.video, player: player)

        client.error = YTMusicError.apiError(message: "mock failure", code: nil)
        if let watchLater = membership.entries(for: self.video, player: player).first {
            await membership.pick(watchLater, for: self.video, player: player)
        }

        #expect(!player.isInWatchLater)
        #expect(membership.entries(for: self.video, player: player).first?.isChecked == false)
        #expect(actions.toast?.isError == true)
    }

    @Test("For a video that isn't playing, the entry adds and removes it directly")
    func otherVideoTogglesDirectly() async {
        let client = self.clientWithWatchLater(selected: false)
        let player = self.makePlayer(client: client, playing: "other-video")
        let actions = YouTubeVideoActions(client: client)
        let membership = YouTubePlaylistMembership(actions: actions)
        await membership.load(for: self.video, player: player)

        if let watchLater = membership.entries(for: self.video, player: player).first {
            await membership.pick(watchLater, for: self.video, player: player)
        }
        #expect(client.watchLaterAdds == ["test-video"])
        #expect(membership.entries(for: self.video, player: player).first?.isChecked == true)
        #expect(actions.toast?.isError == false)

        if let watchLater = membership.entries(for: self.video, player: player).first {
            await membership.pick(watchLater, for: self.video, player: player)
        }
        #expect(client.watchLaterRemovals == ["test-video"])
        #expect(membership.entries(for: self.video, player: player).first?.isChecked == false)
        // The Watch Later page drops the card, as for any playlist.
        #expect(actions.lastPlaylistRemoval?.playlistId == "WL")
        #expect(actions.lastPlaylistRemoval?.videoId == "test-video")
        // The other video's state in the player is untouched.
        #expect(!player.isInWatchLater)
        #expect(client.playlistAdds.isEmpty)
    }

    @Test("A refused edit keeps the checkmark and reports it")
    func failedEditKeepsCheckmark() async {
        let client = self.clientWithWatchLater(selected: true)
        let actions = YouTubeVideoActions(client: client)
        let membership = YouTubePlaylistMembership(actions: actions)
        await membership.load(for: self.video)

        client.error = YTMusicError.apiError(message: "mock failure", code: nil)
        if let watchLater = membership.entries(for: self.video, player: nil).first {
            await membership.pick(watchLater, for: self.video, player: nil)
        }

        #expect(membership.entries(for: self.video, player: nil).first?.isChecked == true)
        #expect(actions.toast?.isError == true)
        #expect(actions.lastPlaylistRemoval == nil)
    }

    @Test("Picking a playlist entry still edits that playlist")
    func playlistEntryEditsPlaylist() async {
        let client = self.clientWithWatchLater(selected: false)
        let membership = YouTubePlaylistMembership(actions: YouTubeVideoActions(client: client))
        await membership.load(for: self.video)

        if let playlist = membership.entries(for: self.video, player: nil).last {
            await membership.pick(playlist, for: self.video, player: nil)
        }

        #expect(client.playlistAdds.map(\.playlistId) == ["PLb"])
        #expect(client.watchLaterAdds.isEmpty)
        #expect(membership.entries(for: self.video, player: nil).map(\.isChecked) == [false, true, true])
    }

    @Test("A list read before a Watch Later edit can't undo it")
    func staleListDoesNotUndoAnEdit() async {
        let client = MockYouTubeClient()
        let player = self.makePlayer(client: client, playing: "test-video")

        let editsAtRead = player.watchLaterEdits
        await player.toggleWatchLater()
        #expect(player.isInWatchLater)

        player.adoptWatchLater(false, videoId: "test-video", editsAtRead: editsAtRead)
        #expect(player.isInWatchLater)

        // Nor does a list for another video.
        player.adoptWatchLater(false, videoId: "other-video", editsAtRead: player.watchLaterEdits)
        #expect(player.isInWatchLater)

        // A list read after the edit is taken.
        player.adoptWatchLater(false, videoId: "test-video", editsAtRead: player.watchLaterEdits)
        #expect(!player.isInWatchLater)
    }

    @Test("An entry drawn before the list loaded does what it showed, not the opposite")
    func entryActsOnWhatItShowed() async {
        // The video playing is already in Watch Later, which a Google
        // account's player learns only from the list.
        let client = self.clientWithWatchLater(selected: true)
        let player = self.makePlayer(client: client, playing: "test-video")
        let actions = YouTubeVideoActions(client: client)
        let membership = YouTubePlaylistMembership(actions: actions)
        // The menu was drawn before the list loaded: Watch Later unchecked.
        let shown = membership.entries(for: self.video, player: player).first
        #expect(shown?.isChecked == false)
        await membership.load(for: self.video, player: player)
        #expect(player.isInWatchLater)

        // Picking it means "add": it's already there, so nothing is removed.
        if let shown {
            await membership.pick(shown, for: self.video, player: player)
        }

        #expect(client.watchLaterRemovals.isEmpty)
        #expect(client.watchLaterAdds.isEmpty)
        #expect(player.isInWatchLater)
        #expect(actions.toast?.isError == false)
        #expect(actions.lastPlaylistRemoval == nil)
    }

    @Test("For a video that isn't playing, a stale entry does what it showed too")
    func staleEntryForAnotherVideo() async {
        let client = self.clientWithWatchLater(selected: false)
        let membership = YouTubePlaylistMembership(actions: YouTubeVideoActions(client: client))
        await membership.load(for: self.video)
        let shown = membership.entries(for: self.video, player: nil).first
        // A reload finds it added elsewhere meanwhile.
        client.addToPlaylistMenu = AddToPlaylistMenu(
            title: nil,
            options: [self.option("WL", selected: true)],
            canCreatePlaylist: false
        )
        await membership.load(for: self.video)

        if let shown {
            await membership.pick(shown, for: self.video, player: nil)
        }

        #expect(client.watchLaterRemovals.isEmpty)
        #expect(membership.entries(for: self.video, player: nil).first?.isChecked == true)
    }

    @Test("A list read entirely while a Watch Later edit is pending can't undo it")
    func listReadDuringAnEditDoesNotUndoIt() async {
        // YouTube still lists the video as not in Watch Later while the add is pending.
        let client = self.clientWithWatchLater(selected: false)
        let player = self.makePlayer(client: client, playing: "test-video")
        let membership = YouTubePlaylistMembership(actions: YouTubeVideoActions(client: client))
        client.beforeWatchLaterEditReturns = {
            client.beforeWatchLaterEditReturns = nil
            await membership.load(for: self.video, player: player)
        }

        // The player bar's button adds it; the list loads and finishes meanwhile.
        await player.toggleWatchLater()

        #expect(client.watchLaterAdds == ["test-video"])
        #expect(player.isInWatchLater)
        #expect(membership.entries(for: self.video, player: player).first?.isChecked == true)
    }
}
