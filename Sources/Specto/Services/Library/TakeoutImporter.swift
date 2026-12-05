import CryptoKit
import Foundation

// MARK: - TakeoutImport

/// What a Google Takeout export holds, as a Guest library to merge (ADR-0072).
struct TakeoutImport: Equatable {
    var library = GuestLibrarySnapshot()
    var history = GuestHistorySnapshot()
    /// The export has history saved as HTML, which isn't read: Takeout offers
    /// JSON for it instead.
    var hasHTMLHistory = false
    /// Files that looked like part of the export but were too large or
    /// couldn't be read.
    var skippedFiles = 0

    var counts: GuestLibraryCounts {
        GuestLibraryCounts(library: self.library, history: self.history)
    }
}

// MARK: - TakeoutImporter

/// Reads the YouTube and YouTube Music part of a Google Takeout export.
///
/// Takeout names its folders, files, and CSV columns in the account's
/// language, so files are recognized by what they hold, not by their names:
/// - subscriptions: rows of a channel ID (`UC…`), its URL, and its title;
/// - a playlist's videos (`<title>-videos.csv`): rows of a video ID and the
///   time it was added; the title comes from the file name;
/// - the playlists list: rows starting with a playlist ID, whose titles map
///   the videos files in the same folder to their playlists. Liked videos
///   (`LL`), Watch Later (`WL`), and Liked music (`LM`) are recognized by
///   that ID, or by an older file's details row, in any language;
/// - music library songs: rows of a video ID, the song's title, its album,
///   and its artists;
/// - watch history, in JSON: an array of entries with a `watch?v=` link and
///   a time. YouTube Music's entries go to the songs' history.
///
/// Formats: Google's Data Portability schema reference for YouTube, and
/// synthetic samples in the tests. No real export was used.
enum TakeoutImporter {
    /// Where Takeout's playlists go: the Guest's YouTube Music playlists or
    /// its YouTube ones. YouTube keeps one set of playlists for both.
    enum PlaylistDestination: String, CaseIterable, Sendable {
        case music
        case video
    }

    struct SourceFile: Sendable {
        let name: String
        let data: Data
        /// The folder the file is in. A playlists list maps the videos files
        /// beside it, so two exports' playlists don't mix.
        var folder = ""
    }

    static let maximumFileCount = 5000
    static let maximumFileSize = 512 * 1024 * 1024

    /// The titles Takeout gives the account's special playlists in English,
    /// for files without an ID that names them. In other languages, such a
    /// file comes in as an ordinary playlist.
    static let likedVideosTitles: Set = ["liked videos"]
    static let likedMusicTitles: Set = ["liked music"]
    static let watchLaterTitles: Set = ["watch later"]

    // MARK: Reading files

    /// Reads the export's files at `urls`; a folder is read with everything
    /// in it. Files other than CSV, JSON, and HTML are skipped.
    static func read(
        urls: [URL],
        destination: PlaylistDestination,
        librarySongsTitle: String,
        now: Date
    ) -> TakeoutImport {
        var files: [SourceFile] = []
        var skipped = 0
        for url in urls where !Task.isCancelled {
            self.collect(url, into: &files, skipped: &skipped)
        }
        guard !Task.isCancelled else { return TakeoutImport() }
        var result = self.read(files: files, destination: destination, librarySongsTitle: librarySongsTitle, now: now)
        result.skippedFiles = skipped
        return result
    }

    private static func collect(_ url: URL, into files: inout [SourceFile], skipped: inout Int) {
        let manager = FileManager.default
        var isDirectory: ObjCBool = false
        guard manager.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        guard isDirectory.boolValue else {
            self.append(url, into: &files, skipped: &skipped)
            return
        }
        let enumerator = manager.enumerator(
            at: url,
            includingPropertiesForKeys: [.isRegularFileKey, .fileSizeKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        while !Task.isCancelled, let item = enumerator?.nextObject() as? URL, files.count < self.maximumFileCount {
            self.append(item, into: &files, skipped: &skipped)
        }
    }

    private static func append(_ url: URL, into files: inout [SourceFile], skipped: inout Int) {
        guard files.count < self.maximumFileCount,
              ["csv", "json", "html"].contains(url.pathExtension.lowercased()),
              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .fileSizeKey]),
              values.isRegularFile == true
        else { return }
        guard (values.fileSize ?? 0) <= self.maximumFileSize,
              let data = try? Data(contentsOf: url, options: .mappedIfSafe)
        else {
            skipped += 1
            return
        }
        files.append(SourceFile(name: url.lastPathComponent, data: data, folder: url.deletingLastPathComponent().path))
    }

    // MARK: Recognizing files

    /// Reads files already in memory. `librarySongsTitle` names the playlist
    /// that holds the music library's songs.
    static func read(
        files: [SourceFile],
        destination: PlaylistDestination,
        librarySongsTitle: String,
        now: Date
    ) -> TakeoutImport {
        var result = TakeoutImport()
        // Per folder, the listed playlists by lowercased title.
        var listedPlaylists: [String: [String: [ListedPlaylist]]] = [:]
        var videoFiles: [VideoFile] = []
        var librarySongs: [Song] = []
        var channels: [GuestChannel] = []

        for file in files {
            // Stop throws the read away, so nothing more needs reading.
            guard !Task.isCancelled else { return TakeoutImport() }
            switch (file.name as NSString).pathExtension.lowercased() {
            case "csv":
                let rows = TakeoutCSV.rows(in: file.data)
                switch self.kind(of: rows) {
                case .subscriptions:
                    channels += self.channels(from: rows, now: now)
                case .playlists:
                    for playlist in self.playlists(from: rows) {
                        listedPlaylists[file.folder, default: [:]][playlist.title.lowercased(), default: []].append(playlist)
                    }
                case .playlistVideos:
                    videoFiles.append(VideoFile(folder: file.folder, title: self.playlistTitle(fileName: file.name), rows: rows))
                case .librarySongs:
                    librarySongs += self.songs(from: rows)
                case nil:
                    continue
                }
            case "json":
                self.readHistory(file.data, into: &result.history)
            case "html":
                if !result.hasHTMLHistory, self.isHTMLHistory(file.data) {
                    result.hasHTMLHistory = true
                }
            default:
                continue
            }
        }

        guard !Task.isCancelled else { return TakeoutImport() }
        result.library.channels = self.unique(channels, key: \.channelId)
        self.addPlaylists(videoFiles, listed: listedPlaylists, into: &result.library, destination: destination)
        if !librarySongs.isEmpty {
            let songs = self.unique(librarySongs, key: \.videoId)
            result.library.playlists.append(GuestPlaylist(
                id: GuestPlaylistID.prefix + "takeout-library-songs",
                title: librarySongsTitle,
                description: nil,
                createdAt: now,
                updatedAt: now,
                entries: songs.enumerated().map { index, song in
                    GuestPlaylist.Entry(id: "takeout-\(index)-\(song.videoId)", song: song, addedAt: now)
                }
            ))
        }
        result.history.entries.sort { $0.playedAt > $1.playedAt }
        result.history.videoEntries.sort { $0.watchedAt > $1.watchedAt }
        return result
    }

    enum CSVKind {
        case subscriptions
        case playlists
        case playlistVideos
        case librarySongs
    }

    /// What a CSV file holds, from its rows after the header. Every data row
    /// must fit, so another CSV isn't read as one of these.
    static func kind(of rows: [[String]]) -> CSVKind? {
        let data = rows.dropFirst().filter { !$0.allSatisfy(\.isEmpty) }
        guard let first = data.first else { return nil }
        // The channel's URL follows its ID, which other channel files lack.
        if data.allSatisfy({ $0.count >= 3 && self.isChannelID($0[0]) && $0[1].hasSuffix("/channel/" + $0[0]) }) {
            return .subscriptions
        }
        if data.allSatisfy({ $0.count >= 5 && self.isPlaylistID($0[0]) }) {
            return .playlists
        }
        // Older exports put the playlist's details above its videos, so any
        // video rows count; the newer ones hold only video rows.
        let videoRows = data.filter(self.isVideoRow)
        if !videoRows.isEmpty, videoRows.count == data.count || self.isOlderPlaylistFile(rows) {
            return .playlistVideos
        }
        if first.count >= 3,
           self.hasNumberedArtistColumns(rows.first),
           data.allSatisfy({ $0.count >= 3 && self.isVideoID($0[0]) && self.date(from: $0[1]) == nil && !$0[1].isEmpty })
        {
            return .librarySongs
        }
        return nil
    }

    /// The music library songs file names its artist columns "Artist Name 1",
    /// "Artist Name 2", and on, numbered in every language, from the fourth
    /// column. Other per-video files, such as the account's uploads, have no
    /// numbered column there.
    private static func hasNumberedArtistColumns(_ header: [String]?) -> Bool {
        guard let header, header.count >= 4,
              let last = header[3].trimmingCharacters(in: .whitespaces).last
        else { return false }
        return last.isASCII && last.isNumber
    }

    /// A video ID and the time it was added, as a playlist's videos file lists them.
    private static func isVideoRow(_ row: [String]) -> Bool {
        row.count >= 2 && self.isVideoID(row[0]) && self.date(from: row[1]) != nil && row.dropFirst(2).allSatisfy(\.isEmpty)
    }

    /// An older export's playlist file: details, then a header and video rows.
    private static func isOlderPlaylistFile(_ rows: [[String]]) -> Bool {
        rows.dropFirst().first.map { $0.count >= 5 && self.isPlaylistID($0[0]) } ?? false
    }

    // MARK: Subscriptions and playlists

    private static func channels(from rows: [[String]], now: Date) -> [GuestChannel] {
        rows.dropFirst().enumerated().compactMap { index, row in
            guard row.count >= 3, self.isChannelID(row[0]) else { return nil }
            let name = row[2].isEmpty ? row[0] : row[2]
            // Takeout has no subscription dates; the file's order is kept.
            return GuestChannel(
                YouTubeChannel(channelId: row[0], name: name),
                subscribedAt: now.addingTimeInterval(-Double(index) / 1000)
            )
        }
    }

    /// A playlist as the playlists list names it.
    private struct ListedPlaylist {
        let id: String
        let title: String
        let createdAt: Date?
    }

    /// Adds every videos file, with the ID the playlists list in its folder
    /// gives it. A file without an ID is known by its title and the video
    /// added to it first, which come from the file alone: the ID doesn't
    /// change with the other files chosen, a later export of the playlist
    /// keeps it, and two playlists with one title stay apart.
    private static func addPlaylists(
        _ files: [VideoFile],
        listed: [String: [String: [ListedPlaylist]]],
        into library: inout GuestLibrarySnapshot,
        destination: PlaylistDestination
    ) {
        let matched = files.map { file in
            self.match(file, in: listed[file.folder] ?? [:])
        }
        for (file, playlists) in matched {
            // A title listed twice in one export names no playlist for sure.
            let listedOne = playlists?.count == 1 ? playlists?.first : nil
            let source = PlaylistSource(
                id: file.detailID ?? listedOne?.id,
                createdAt: listedOne?.createdAt,
                fallbackID: self.digest(of: file.title.lowercased() + "\n" + (file.firstVideo ?? ""))
            )
            self.addPlaylist(file, source: source, into: &library, destination: destination)
        }
    }

    /// Where a videos file's playlist comes from: its playlist ID when the
    /// export gives one, otherwise an ID made from the file.
    private struct PlaylistSource {
        let id: String?
        let createdAt: Date?
        let fallbackID: String
    }

    /// The listed playlists a videos file belongs to. Takeout may translate
    /// the "-videos" ending of its name too, so "Výlet-videa" is "Výlet" when
    /// the list names that and not the whole title.
    private static func match(
        _ file: VideoFile,
        in listed: [String: [ListedPlaylist]]
    ) -> (file: VideoFile, listed: [ListedPlaylist]?) {
        if let playlists = listed[file.title.lowercased()] {
            return (file, playlists)
        }
        guard let dash = file.title.lastIndex(of: "-") else { return (file, nil) }
        let title = file.title[..<dash].trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty, let playlists = listed[title.lowercased()] else { return (file, nil) }
        var renamed = file
        renamed.title = title
        return (renamed, playlists)
    }

    /// A playlist's videos file.
    private struct VideoFile {
        let folder: String
        var title: String
        let rows: [[String]]

        /// The playlist ID in an older file's details row.
        var detailID: String? {
            guard self.rows.count > 1, self.rows[1].count >= 5, TakeoutImporter.isPlaylistID(self.rows[1][0]) else { return nil }
            return self.rows[1][0]
        }

        /// The video added first, with the second it was added, which a
        /// playlist keeps as it grows.
        var firstVideo: String? {
            let added = self.rows.compactMap { row -> (videoId: String, date: Date)? in
                guard TakeoutImporter.isVideoRow(row), let date = TakeoutImporter.date(from: row[1]) else { return nil }
                return (row[0], date)
            }
            // The earliest by its full time; a tie goes to the lower video
            // ID, so the rows' order doesn't change the ID.
            guard let first = added.min(by: { ($0.date, $0.videoId) < ($1.date, $1.videoId) }) else { return nil }
            return "\(first.videoId)@\(Int64(first.date.timeIntervalSince1970.rounded(.down)))"
        }
    }

    /// The account's special lists, which Takeout exports as playlists.
    enum SpecialList {
        case likedVideos
        case watchLater
        case likedMusic
    }

    /// `LL` and `WL` start the IDs of Liked videos and Watch Later, which
    /// older exports end with the channel's ID; `LM` is Liked music.
    static func specialList(forPlaylistID id: String) -> SpecialList? {
        if id == "LM" {
            return .likedMusic
        }
        if id.hasPrefix("LL") {
            return .likedVideos
        }
        if id.hasPrefix("WL") {
            return .watchLater
        }
        return nil
    }

    private static func specialList(forTitle title: String) -> SpecialList? {
        let key = title.lowercased()
        if self.likedVideosTitles.contains(key) {
            return .likedVideos
        }
        if self.watchLaterTitles.contains(key) {
            return .watchLater
        }
        if self.likedMusicTitles.contains(key) {
            return .likedMusic
        }
        return nil
    }

    /// The playlists list. The title is the column named "Playlist Title
    /// (Original)", or the third one in other languages.
    private static func playlists(from rows: [[String]]) -> [ListedPlaylist] {
        let header = rows.first?.map { $0.lowercased() } ?? []
        let titleIndex = header.firstIndex(of: "playlist title (original)") ?? 2
        let createdIndex = header.firstIndex(of: "playlist create timestamp") ?? 4
        return rows.dropFirst().compactMap { row in
            guard row.count > titleIndex, self.isPlaylistID(row[0]), !row[titleIndex].isEmpty else { return nil }
            let createdAt = row.count > createdIndex ? self.date(from: row[createdIndex]) : nil
            return ListedPlaylist(id: row[0], title: row[titleIndex], createdAt: createdAt)
        }
    }

    /// "Road trip-videos.csv" holds the videos of "Road trip".
    static func playlistTitle(fileName: String) -> String {
        var title = (fileName as NSString).deletingPathExtension
        if title.lowercased().hasSuffix("-videos") {
            title.removeLast("-videos".count)
        }
        return title.trimmingCharacters(in: .whitespaces)
    }

    /// Adds a videos file: to Liked videos, Watch Later, or Liked music when
    /// its ID, or without one its English title, names that list; otherwise
    /// as an own playlist.
    private static func addPlaylist(
        _ file: VideoFile,
        source: PlaylistSource,
        into library: inout GuestLibrarySnapshot,
        destination: PlaylistDestination
    ) {
        let title = file.title
        let items: [(videoId: String, addedAt: Date)] = file.rows.compactMap { row in
            guard self.isVideoRow(row), let addedAt = self.date(from: row[1]) else { return nil }
            return (row[0], addedAt)
        }
        let unique = self.unique(items, key: \.videoId)
        guard let firstAdded = unique.first?.addedAt else { return }
        switch source.id.map(self.specialList(forPlaylistID:)) ?? self.specialList(forTitle: title) {
        case .likedVideos:
            library.likedVideos += unique.map { GuestVideoEntry(video: .placeholder(videoId: $0.videoId), addedAt: $0.addedAt) }
            return
        case .watchLater:
            library.watchLater += unique.map { GuestVideoEntry(video: .placeholder(videoId: $0.videoId), addedAt: $0.addedAt) }
            return
        case .likedMusic:
            library.likedSongs += unique.map {
                GuestLikedSong(song: .guestPlaceholder(videoId: $0.videoId), likedAt: $0.addedAt)
            }
            return
        case nil:
            break
        }
        let id = GuestPlaylistID.prefix + "takeout-" + (source.id ?? source.fallbackID)
        let created = source.createdAt ?? unique.map(\.addedAt).reduce(firstAdded, min)
        let updated = unique.map(\.addedAt).reduce(firstAdded, max)
        switch destination {
        case .music:
            library.playlists.append(GuestPlaylist(
                id: id,
                title: title,
                description: nil,
                createdAt: created,
                updatedAt: updated,
                entries: unique.enumerated().map { index, item in
                    GuestPlaylist.Entry(
                        id: "takeout-\(index)-\(item.videoId)",
                        song: .guestPlaceholder(videoId: item.videoId),
                        addedAt: item.addedAt
                    )
                }
            ))
        case .video:
            library.videoPlaylists.append(GuestVideoPlaylist(
                id: id,
                title: title,
                createdAt: created,
                updatedAt: updated,
                entries: unique.enumerated().map { index, item in
                    GuestVideoPlaylist.Entry(
                        id: "takeout-\(index)-\(item.videoId)",
                        video: .placeholder(videoId: item.videoId),
                        addedAt: item.addedAt
                    )
                }
            ))
        }
    }

    // MARK: Music library songs

    /// The columns are named "Song Title", "Album Title", and "Artist Name 1"
    /// and on in English; in other languages they're taken in that order.
    private static func songs(from rows: [[String]]) -> [Song] {
        let header = rows.first?.map { $0.lowercased() } ?? []
        let titleIndex = header.firstIndex(of: "song title") ?? 1
        let artistIndexes: [Int] = {
            let named = header.indices.filter { header[$0].hasPrefix("artist name") }
            return named.isEmpty ? Array(3 ..< max(header.count, 4)) : named
        }()
        return rows.dropFirst().compactMap { row in
            guard row.count > titleIndex, self.isVideoID(row[0]) else { return nil }
            let title = row[titleIndex].isEmpty ? row[0] : row[titleIndex]
            let artists = artistIndexes.compactMap { index -> Artist? in
                guard index < row.count, !row[index].isEmpty else { return nil }
                return Artist(id: "", name: row[index])
            }
            return Song(id: row[0], title: title, artists: artists, videoId: row[0])
        }
    }

    // MARK: Watch history

    /// Reads `watch-history.json`: an array of entries such as
    /// `{"header": "YouTube", "title": "Watched …", "titleUrl":
    /// "https://www.youtube.com/watch?v=…", "subtitles": [{"name": …, "url":
    /// …}], "time": "2024-05-01T12:00:00.000Z"}`. Other JSON is skipped.
    private static func readHistory(_ data: Data, into history: inout GuestHistorySnapshot) {
        guard let entries = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]] else { return }
        for entry in entries {
            guard let link = entry["titleUrl"] as? String,
                  let url = URL(string: link),
                  let videoId = self.videoID(fromWatchURL: url),
                  let time = (entry["time"] as? String).flatMap(self.date(from:))
            else { continue }
            let subtitle = (entry["subtitles"] as? [[String: Any]])?.first
            let channelName = subtitle?["name"] as? String
            let channelId = (subtitle?["url"] as? String).flatMap { URL(string: $0) }.flatMap(self.channelID(fromURL:))
            let title = self.historyTitle(entry["title"] as? String, link: link) ?? videoId
            let isMusic = (entry["header"] as? String) == "YouTube Music" || url.host == "music.youtube.com"
            let id = "takeout-\(videoId)-\(Int(time.timeIntervalSince1970))"
            if isMusic {
                let artistName = channelName.map(self.withoutTopicSuffix)
                let song = title == videoId
                    ? Song.guestPlaceholder(videoId: videoId)
                    : Song(
                        id: videoId,
                        title: title,
                        artists: artistName.map { [Artist(id: channelId ?? "", name: $0)] } ?? [],
                        videoId: videoId
                    )
                history.entries.append(GuestHistoryEntry(id: id, song: song, playedAt: time))
            } else {
                let video = title == videoId
                    ? GuestVideo.placeholder(videoId: videoId)
                    : GuestVideo(YouTubeVideo(
                        videoId: videoId,
                        title: title,
                        channelName: channelName,
                        channelId: channelId,
                        thumbnailURL: URL(string: "https://i.ytimg.com/vi/\(videoId)/mqdefault.jpg")
                    ))
                history.videoEntries.append(GuestWatchEntry(id: id, video: video, watchedAt: time, position: 0, duration: nil))
            }
        }
    }

    /// The entry's title without the English "Watched " in front. A removed
    /// video's title is its link, which gives nothing to show.
    private static func historyTitle(_ title: String?, link: String) -> String? {
        guard var title, !title.isEmpty, !title.contains(link) else { return nil }
        if title.hasPrefix("Watched ") {
            title.removeFirst("Watched ".count)
        }
        return title.isEmpty ? nil : title
    }

    private static func withoutTopicSuffix(_ name: String) -> String {
        name.hasSuffix(" - Topic") ? String(name.dropLast(" - Topic".count)) : name
    }

    /// Searches the bytes, so a cut through a character doesn't hide the
    /// links behind it.
    private static func isHTMLHistory(_ data: Data) -> Bool {
        data.prefix(4 * 1024 * 1024).range(of: Data("youtube.com/watch?v=".utf8)) != nil
    }

    // MARK: IDs and dates

    static func isVideoID(_ value: String) -> Bool {
        value.utf8.count == 11 && value.utf8.allSatisfy(self.isIDCharacter)
    }

    static func isChannelID(_ value: String) -> Bool {
        value.utf8.count == 24 && value.hasPrefix("UC") && value.utf8.allSatisfy(self.isIDCharacter)
    }

    static func isPlaylistID(_ value: String) -> Bool {
        if value == "LL" || value == "WL" || value == "LM" {
            return true
        }
        return value.utf8.count >= 12 && !self.isChannelID(value) && value.utf8.allSatisfy(self.isIDCharacter)
    }

    private static func isIDCharacter(_ byte: UInt8) -> Bool {
        switch byte {
        case UInt8(ascii: "a") ... UInt8(ascii: "z"),
             UInt8(ascii: "A") ... UInt8(ascii: "Z"),
             UInt8(ascii: "0") ... UInt8(ascii: "9"),
             UInt8(ascii: "-"), UInt8(ascii: "_"):
            true
        default:
            false
        }
    }

    static func videoID(fromWatchURL url: URL) -> String? {
        guard url.path == "/watch",
              let value = URLComponents(url: url, resolvingAgainstBaseURL: false)?
              .queryItems?.first(where: { $0.name == "v" })?.value,
              self.isVideoID(value)
        else { return nil }
        return value
    }

    static func channelID(fromURL url: URL) -> String? {
        let parts = url.pathComponents
        guard let index = parts.firstIndex(of: "channel"), index + 1 < parts.count,
              self.isChannelID(parts[index + 1])
        else { return nil }
        return parts[index + 1]
    }

    /// ISO 8601 with or without fractions of a second, as Takeout writes it.
    static func date(from value: String) -> Date? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 20, trimmed.first?.isNumber == true else { return nil }
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: trimmed) {
            return date
        }
        if trimmed.hasSuffix(" UTC") {
            // Older exports write "2019-01-01 12:00:00 UTC".
            return formatter.date(from: trimmed.dropLast(4).replacingOccurrences(of: " ", with: "T") + "Z")
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: trimmed)
    }

    /// A stable ID for a playlist the playlists list doesn't name.
    private static func digest(of title: String) -> String {
        SHA256.hash(data: Data(title.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    private static func unique<Item>(_ items: [Item], key: KeyPath<Item, String>) -> [Item] {
        var seen = Set<String>()
        return items.filter { seen.insert($0[keyPath: key]).inserted }
    }
}
