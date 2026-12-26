import Foundation

// MARK: - YTMusicClient + GuestLibrary

/// While the Guest is active, account methods answer from `GuestLibrary` on this
/// Mac instead of the server (ADR-0069). Public methods are untouched, so the
/// screens get the same models either way.
extension YTMusicClient {
    // MARK: - Reads

    func guestLikedSongsResponse() -> LikedSongsResponse {
        let songs = self.guestLibrary.likedSongs
        self.guestRepairPlaceholders(songs)
        return LikedSongsResponse(songs: songs, continuationToken: nil)
    }

    /// Liked Music or a local playlist; nil for any other ID, which the server answers.
    func guestPlaylistResponse(id: String) throws -> PlaylistTracksResponse? {
        if LikedMusicPlaylist.matches(id: id) {
            let songs = self.guestLibrary.likedSongs
            self.guestRepairPlaceholders(songs)
            let base = LikedMusicPlaylist.playlist
            let playlist = Playlist(
                id: base.id,
                title: base.title,
                description: nil,
                thumbnailURL: songs.first?.thumbnailURL,
                trackCount: songs.count
            )
            return PlaylistTracksResponse(
                detail: PlaylistDetail(playlist: playlist, tracks: songs),
                continuationToken: nil
            )
        }
        guard GuestPlaylistID.isLocal(id) else { return nil }
        guard let playlist = self.guestLibrary.playlist(id: id) else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
        self.guestRepairPlaceholders(playlist.entries.map(\.song))
        return PlaylistTracksResponse(
            detail: PlaylistDetail(playlist: Self.guestPlaylistSummary(playlist), tracks: Self.guestTracks(playlist)),
            continuationToken: nil
        )
    }

    func guestPlaylistTracks(id: String) -> [Song]? {
        if LikedMusicPlaylist.matches(id: id) {
            return self.guestLibrary.likedSongs
        }
        guard GuestPlaylistID.isLocal(id) else { return nil }
        return self.guestLibrary.playlist(id: id).map(Self.guestTracks) ?? []
    }

    func guestLibraryPlaylists() -> [Playlist] {
        let liked = self.guestLibrary.likedSongs
        let likedPlaylist = Playlist(
            id: LikedMusicPlaylist.id,
            title: LikedMusicPlaylist.playlist.title,
            description: nil,
            thumbnailURL: liked.first?.thumbnailURL,
            trackCount: liked.count
        )
        let own = self.guestLibrary.playlists.map(Self.guestPlaylistSummary)
        return [likedPlaylist] + own + self.guestLibrary.savedPlaylists
    }

    func guestLibraryContent() -> LibraryContentParser.LibraryContent {
        LibraryContentParser.LibraryContent(
            playlists: self.guestLibraryPlaylists(),
            albums: self.guestLibrary.savedAlbums,
            artists: self.guestLibrary.artists,
            podcastShows: self.guestLibrary.podcastShows,
            uploadedSongsPlaylist: nil,
            albumsSource: .dedicated,
            artistsSource: .dedicated,
            accountScope: FavoritesManager.guestScopeID
        )
    }

    func guestAddToPlaylistOptions(videoId: String) -> AddToPlaylistMenu {
        let options = self.guestLibrary.playlists.map { playlist in
            AddToPlaylistOption(
                playlistId: playlist.id,
                title: playlist.title,
                subtitle: nil,
                thumbnailURL: playlist.entries.first?.song.thumbnailURL,
                isSelected: playlist.entries.contains { $0.song.videoId == videoId },
                privacyStatus: .private
            )
        }
        return AddToPlaylistMenu(title: nil, options: options, canCreatePlaylist: true)
    }

    /// History grouped by day for the past week, then by month, like the server's.
    func guestHistory(calendar: Calendar = .current, now: Date = Date()) -> HomeResponse {
        HomeResponse(sections: Self.guestHistorySections(
            self.guestLibrary.historyEntries,
            calendar: calendar,
            now: now
        ))
    }

    static func guestHistorySections(
        _ entries: [GuestHistoryEntry],
        calendar: Calendar,
        now: Date,
        locale: Locale = .current
    ) -> [HomeSection] {
        let today = calendar.startOfDay(for: now)
        let weekAgo = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let dayFormatter = DateFormatter()
        dayFormatter.locale = locale
        dayFormatter.calendar = calendar
        dayFormatter.timeZone = calendar.timeZone
        dayFormatter.dateStyle = .medium
        dayFormatter.timeStyle = .none
        dayFormatter.doesRelativeDateFormatting = true
        // Headings start a sentence: "Today", "Diciembre de 2026", "1 déc. 2026".
        dayFormatter.formattingContext = .beginningOfSentence
        let monthFormatter = DateFormatter()
        monthFormatter.locale = locale
        monthFormatter.calendar = calendar
        monthFormatter.timeZone = calendar.timeZone
        monthFormatter.setLocalizedDateFormatFromTemplate("MMMMyyyy")
        monthFormatter.formattingContext = .beginningOfSentence

        var sections: [HomeSection] = []
        var currentKey: String?
        var currentTitle = ""
        var currentItems: [HomeSectionItem] = []
        var seenInSection = Set<String>()

        func closeSection() {
            guard let key = currentKey, !currentItems.isEmpty else { return }
            sections.append(HomeSection(id: "guest-history-\(key)", title: currentTitle, items: currentItems))
        }

        for entry in entries {
            let day = calendar.startOfDay(for: entry.playedAt)
            let key: String
            let title: String
            if day >= weekAgo {
                let components = calendar.dateComponents([.year, .month, .day], from: day)
                key = "\(components.year ?? 0)-\(components.month ?? 0)-\(components.day ?? 0)"
                title = dayFormatter.string(from: day)
            } else {
                let components = calendar.dateComponents([.year, .month], from: day)
                key = "\(components.year ?? 0)-\(components.month ?? 0)"
                title = monthFormatter.string(from: day)
            }
            if key != currentKey {
                closeSection()
                currentKey = key
                currentTitle = title
                currentItems = []
                seenInSection = []
            }
            // A song played twice the same day shows once, at its latest play.
            guard seenInSection.insert(entry.song.videoId).inserted else { continue }
            currentItems.append(.song(entry.song))
        }
        closeSection()
        return sections
    }

    // MARK: - Mutations

    func guestRateSong(videoId: String, rating: LikeStatus) async throws {
        try self.guestRequireWritableLibrary()
        let song = await self.guestSongMetadata(videoId: videoId)
        // A cancelled rating must not land after the one that replaced it.
        try Task.checkCancellation()
        self.guestLibrary.setRating(rating, song: song)
    }

    func guestAddSongToPlaylist(videoId: String, playlistId: String) async throws {
        try self.guestRequireWritableLibrary()
        guard self.guestLibrary.playlist(id: playlistId) != nil else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
        let song = await self.guestSongMetadata(videoId: videoId)
        try Task.checkCancellation()
        // The playlist may have been deleted while the metadata loaded.
        guard self.guestLibrary.addSong(song, toPlaylist: playlistId) else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
    }

    func guestRemoveSongFromPlaylist(videoId: String, setVideoId: String, playlistId: String) throws {
        try self.guestRequireWritableLibrary()
        let entryId = setVideoId.isEmpty ? nil : setVideoId
        guard self.guestLibrary.removeSong(videoId: videoId, entryId: entryId, fromPlaylist: playlistId) else {
            throw YTMusicError.apiError(message: "Song not found in playlist", code: 404)
        }
    }

    func guestCreatePlaylist(title: String, description: String?, videoIds: [String]) async throws -> String {
        try self.guestRequireWritableLibrary()
        // A long list of unseen songs is filled in later, a batch at a time.
        let fetchesMissing = videoIds.count <= Self.guestRepairBatchLimit
        var songs: [Song] = []
        for videoId in videoIds {
            await songs.append(self.guestSongMetadata(videoId: videoId, fetchesMissing: fetchesMissing))
        }
        // A save the user cancelled leaves no playlist behind.
        try Task.checkCancellation()
        let playlistId = self.guestLibrary.createPlaylist(title: title, description: description, songs: songs)
        if !fetchesMissing {
            self.guestRepairPlaceholders(songs)
        }
        return playlistId
    }

    func guestDeletePlaylist(playlistId: String) throws {
        try self.guestRequireWritableLibrary()
        guard self.guestLibrary.deletePlaylist(id: playlistId) else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
    }

    func guestSubscribeToPlaylist(playlistId: String) async throws {
        try self.guestRequireWritableLibrary()
        let bareId = Self.guestBarePlaylistId(playlistId)
        if let album = self.guestLibrary.albumHint(playlistId: playlistId)
            ?? self.guestLibrary.albumHint(playlistId: bareId)
        {
            self.guestLibrary.saveAlbum(album)
            return
        }
        if let playlist = self.guestLibrary.playlistHint(id: playlistId)
            ?? self.guestLibrary.playlistHint(id: bareId)
        {
            self.guestLibrary.savePlaylist(playlist)
            return
        }
        // Nothing seen yet: ask the server what this is, without signing in.
        let detail = try await self.getPlaylist(id: bareId).detail
        try Task.checkCancellation()
        if bareId.hasPrefix("OLAK") || bareId.hasPrefix("MPRE") {
            self.guestLibrary.saveAlbum(Album(
                id: detail.id,
                title: detail.title,
                artists: detail.author.map { [$0] },
                thumbnailURL: detail.thumbnailURL,
                year: nil,
                trackCount: detail.trackCount,
                libraryTargetId: bareId
            ))
        } else {
            self.guestLibrary.savePlaylist(Playlist(
                id: detail.id,
                title: detail.title,
                description: detail.description,
                thumbnailURL: detail.thumbnailURL,
                trackCount: detail.trackCount,
                author: detail.author
            ))
        }
    }

    func guestUnsubscribeFromPlaylist(playlistId: String) throws {
        try self.guestRequireWritableLibrary()
        if !self.guestLibrary.removeSaved(playlistId: playlistId) {
            self.guestLibrary.removeSaved(playlistId: Self.guestBarePlaylistId(playlistId))
        }
    }

    func guestSubscribeToPodcast(showId: String) async throws {
        try self.guestRequireWritableLibrary()
        if let show = self.guestLibrary.podcastHint(showId: showId) {
            self.guestLibrary.subscribe(podcast: show)
            return
        }
        let detail = try await self.getPodcastShow(browseId: showId)
        try Task.checkCancellation()
        self.guestLibrary.subscribe(podcast: detail.show)
    }

    func guestUnsubscribeFromPodcast(showId: String) throws {
        try self.guestRequireWritableLibrary()
        self.guestLibrary.unsubscribe(podcastId: showId)
    }

    func guestSubscribeToArtist(channelId: String) async throws {
        try self.guestRequireWritableLibrary()
        if let artist = self.guestLibrary.artistHint(channelId: channelId) {
            self.guestLibrary.subscribe(artist: artist, channelId: channelId)
            return
        }
        let detail = try await self.getArtist(id: channelId)
        try Task.checkCancellation()
        self.guestLibrary.subscribe(artist: detail.artist, channelId: channelId)
    }

    func guestUnsubscribeFromArtist(channelId: String) throws {
        try self.guestRequireWritableLibrary()
        self.guestLibrary.unsubscribe(artistChannelId: channelId)
    }

    /// Refuses a change the library file can't take, so the caller reports a
    /// failure instead of a change that is gone at the next launch.
    private func guestRequireWritableLibrary() throws {
        guard self.guestLibrary.canChangeLibrary else {
            throw YTMusicError.apiError(message: "The Guest library on this Mac is read-only", code: nil)
        }
    }

    /// A playlist ID without the `VL` browse prefix, as albums are stored.
    private static func guestBarePlaylistId(_ playlistId: String) -> String {
        playlistId.hasPrefix("VL") ? String(playlistId.dropFirst(2)) : playlistId
    }

    /// A playlist kept on this Mac belongs to the Guest. Its ID never goes to
    /// YouTube, even when a shortcut kept it past signing in.
    static func rejectGuestOnlyPlaylist(_ playlistId: String) throws {
        guard !GuestPlaylistID.isLocal(playlistId) else {
            throw YTMusicError.apiError(message: "Playlist not found", code: 404)
        }
    }

    // MARK: - Metadata

    /// The song's title and artwork: from what the app already showed, else from
    /// the public `next` endpoint, else a placeholder that is filled in later.
    func guestSongMetadata(videoId: String, fetchesMissing: Bool = true) async -> Song {
        if let hint = self.guestLibrary.songHint(videoId: videoId) {
            return hint
        }
        guard fetchesMissing, let song = try? await self.getSong(videoId: videoId) else {
            return .guestPlaceholder(videoId: videoId)
        }
        self.guestLibrary.rememberSong(song)
        return song
    }

    /// Placeholders get another try whenever a list that shows them is read,
    /// a few at a time, so a song liked offline gets its title once online.
    private func guestRepairPlaceholders(_ songs: some Sequence<Song>) {
        let library = self.guestLibrary
        let videoIds = library.beginRepairs(songs, limit: Self.guestRepairBatchLimit)
        guard !videoIds.isEmpty else { return }
        Task { [weak self] in
            for videoId in videoIds {
                // Stops once the Guest leaves: a later lookup would go out
                // under the account that signed in.
                if let self, self.usesGuestLibrary, let song = try? await self.getSong(videoId: videoId) {
                    library.fillInMetadata(song)
                }
                library.endRepair(videoId: videoId)
            }
        }
    }

    private static let guestRepairBatchLimit = 25

    // MARK: - Helpers

    static func guestPlaylistSummary(_ playlist: GuestPlaylist) -> Playlist {
        Playlist(
            id: playlist.id,
            title: playlist.title,
            description: playlist.description,
            thumbnailURL: playlist.entries.first?.song.thumbnailURL,
            trackCount: playlist.entries.count,
            author: nil,
            canDelete: true
        )
    }

    static func guestTracks(_ playlist: GuestPlaylist) -> [Song] {
        playlist.entries.map { entry in
            var song = entry.song
            song.playlistSetVideoId = entry.id
            return song
        }
    }

    /// Applies what the Guest library knows to a song the server described.
    func guestAnnotated(_ song: Song) -> Song {
        var song = song
        song.likeStatus = self.guestLibrary.likeStatus(videoId: song.videoId)
        song.isInLibrary = nil
        song.feedbackTokens = nil
        return song
    }
}

// MARK: - Guest mixes

/// Mixes from the Guest's likes (ADR-0071): a Home shelf of liked songs,
/// each starting that song's radio, and radio that leaves out what the Guest
/// disliked.
extension YTMusicClient {
    static let guestMixesSectionID = "guest-mixes-from-likes"
    static let guestMixesCap = 10
    /// How many pages in a row a mix skips when the Guest's dislikes empty them.
    static let guestMixSkippedPagesCap = 3

    /// The "Mixes From Your Likes" shelf for the Guest's Home, or nil when it
    /// has liked nothing.
    func guestMixesSection(calendar: Calendar = .current, now: Date = Date()) -> HomeSection? {
        let day = calendar.ordinality(of: .day, in: .era, for: now) ?? 0
        let seeds = Self.guestMixSeeds(from: self.guestLibrary.likedSongs, day: day)
        guard !seeds.isEmpty else { return nil }
        self.guestRepairPlaceholders(seeds)
        return HomeSection(
            id: Self.guestMixesSectionID,
            title: String(localized: "Mixes From Your Likes"),
            items: seeds.map { .song($0) }
        )
    }

    /// Up to `limit` liked songs, one per artist, newest liked first. With
    /// more artists than that, the window moves on by `limit` each day, so
    /// the shelf changes from day to day and stays put within one.
    static func guestMixSeeds(from liked: [Song], day: Int, limit: Int = guestMixesCap) -> [Song] {
        var artists = Set<String>()
        let onePerArtist = liked.filter { song in
            let artist = song.artists.first
            let key = artist.map { $0.id.isEmpty ? $0.name.lowercased() : $0.id } ?? song.videoId
            return artists.insert(key).inserted
        }
        guard onePerArtist.count > limit, limit > 0 else { return Array(onePerArtist.prefix(max(limit, 0))) }
        let start = (day % onePerArtist.count) * limit % onePerArtist.count
        let rotated = onePerArtist[start...] + onePerArtist[..<start]
        return Array(rotated.prefix(limit))
    }

    /// `songs` without the ones the Guest disliked, keeping `seed`, the song
    /// a radio or mix starts from. Unchanged for a Google account, whose
    /// radio YouTube Music already shapes.
    func guestRemovingDisliked(_ songs: [Song], keeping seed: String?) -> [Song] {
        guard self.usesGuestLibrary else { return songs }
        let disliked = self.guestLibrary.dislikedVideoIds
        guard !disliked.isEmpty else { return songs }
        return songs.filter { $0.videoId == seed || !disliked.contains($0.videoId) }
    }

    func guestRemovingDisliked(_ result: RadioQueueResult, keeping seed: String?) -> RadioQueueResult {
        RadioQueueResult(
            songs: self.guestRemovingDisliked(result.songs, keeping: seed),
            continuationToken: result.continuationToken
        )
    }
}
