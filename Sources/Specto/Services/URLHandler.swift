import Foundation

// MARK: - URLHandler

/// Handles parsing and routing of YouTube Music URLs, regular YouTube watch
/// links, and Specto custom-scheme URLs.
///
/// Supports URLs like:
/// - `https://music.youtube.com/watch?v=dQw4w9WgXcQ` - Play song
/// - `https://music.youtube.com/playlist?list=PLxxx` - Open playlist
/// - `https://music.youtube.com/browse/MPRExxx` - Open album
/// - `https://music.youtube.com/browse/VLPLxxx` - Open playlist (browse format)
/// - `https://music.youtube.com/channel/UCxxx` - Open artist
/// - `https://music.youtube.com/browse/MPLAUCxxx` - Open library artist
/// - `https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s` - Play regular YouTube video
/// - `https://youtu.be/dQw4w9WgXcQ?t=90` - Play regular YouTube video
/// - `https://www.youtube.com/shorts/xxx`, `/live/xxx`, `/embed/xxx` - Play regular YouTube video
/// - `https://www.youtube.com/playlist?list=PLxxx` - Open YouTube playlist
/// - `https://www.youtube.com/channel/UCxxx` - Open YouTube channel
/// - `specto://open?url=https%3A%2F%2F…` - Any of the links above, wrapped (the Chrome extension, ADR-0059)
/// - `specto://play?v=dQw4w9WgXcQ` - Custom scheme for song
/// - `specto://playlist?list=PLxxx` - Custom scheme for playlist
/// - `specto://album?id=MPRExxx` - Custom scheme for album
/// - `specto://artist?id=UCxxx` - Custom scheme for artist
enum URLHandler {
    // MARK: - Types

    /// Represents the type of content from a parsed URL.
    enum ParsedContent: Equatable {
        /// A song/video to play.
        case song(videoId: String)

        /// A playlist to open.
        case playlist(id: String)

        /// An album to open.
        case album(id: String)

        /// An artist/channel to open.
        case artist(id: String)

        /// A regular YouTube video to play (switches to the video source),
        /// from `startTime` seconds when the link has a timestamp.
        case youtubeVideo(videoId: String, startTime: Double? = nil)

        /// A playlist on regular YouTube.
        case youtubePlaylist(id: String)

        /// A channel on regular YouTube.
        case youtubeChannel(id: String)
    }

    // MARK: - URL Parsing

    /// Parses a supported URL and returns the content type.
    /// - Parameter url: The URL to parse.
    /// - Returns: The parsed content, or nil if the URL is not recognized.
    static func parse(_ url: URL) -> ParsedContent? {
        // Handle custom scheme
        if url.scheme == "specto" {
            return self.parseSpectoURL(url)
        }

        // Handle YouTube Music web URLs
        if self.isYouTubeMusicURL(url) {
            return self.parseYouTubeMusicURL(url)
        }

        // Handle regular YouTube web URLs (www.youtube.com, youtu.be)
        if let youtubeContent = parseYouTubeURL(url) {
            return youtubeContent
        }

        return nil
    }

    /// Checks if a URL is a YouTube Music URL.
    private static func isYouTubeMusicURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return host == "music.youtube.com" || host == "www.music.youtube.com"
    }

    /// Parses regular YouTube URLs: videos (`/watch?v=`, `youtu.be/`,
    /// `/shorts/`, `/live/`, `/embed/`), playlists and channels.
    private static func parseYouTubeURL(_ url: URL) -> ParsedContent? {
        guard let host = url.host?.lowercased() else { return nil }
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        let pathComponents = url.pathComponents.filter { $0 != "/" }

        if host == "youtu.be" || host == "www.youtu.be" {
            guard let videoId = pathComponents.first, Self.isVideoId(videoId) else { return nil }
            return .youtubeVideo(videoId: videoId, startTime: Self.startTime(in: components))
        }

        guard host == "youtube.com" || host == "www.youtube.com" || host == "m.youtube.com" else {
            return nil
        }

        switch pathComponents.first?.lowercased() {
        case "watch" where pathComponents.count == 1:
            guard let videoId = Self.queryValue(for: "v", in: queryItems), Self.isVideoId(videoId) else { return nil }
            return .youtubeVideo(videoId: videoId, startTime: Self.startTime(in: components))
        case "embed":
            return Self.parseYouTubeEmbed(pathComponents: pathComponents, components: components)
        case "shorts", "live", "v":
            guard pathComponents.count >= 2, Self.isVideoId(pathComponents[1]) else { return nil }
            return .youtubeVideo(videoId: pathComponents[1], startTime: Self.startTime(in: components))
        case "playlist" where pathComponents.count == 1:
            guard let listId = Self.queryValue(for: "list", in: queryItems), !listId.isEmpty else { return nil }
            return .youtubePlaylist(id: listId)
        case "channel":
            guard pathComponents.count >= 2, Artist.isChannelId(pathComponents[1]) else { return nil }
            return .youtubeChannel(id: pathComponents[1])
        default:
            return nil
        }
    }

    /// `/embed/<video>`, or the embeds of a playlist (`/embed/videoseries?list=`)
    /// and of a channel's live stream (`/embed/live_stream?channel=`).
    private static func parseYouTubeEmbed(pathComponents: [String], components: URLComponents?) -> ParsedContent? {
        guard pathComponents.count >= 2 else { return nil }
        let queryItems = components?.queryItems ?? []
        switch pathComponents[1] {
        case "videoseries":
            guard let listId = Self.queryValue(for: "list", in: queryItems), !listId.isEmpty else { return nil }
            return .youtubePlaylist(id: listId)
        case "live_stream":
            guard let channelId = Self.queryValue(for: "channel", in: queryItems), Artist.isChannelId(channelId) else { return nil }
            return .youtubeChannel(id: channelId)
        case let videoId where Self.isVideoId(videoId):
            return .youtubeVideo(videoId: videoId, startTime: Self.startTime(in: components))
        default:
            return nil
        }
    }

    /// Whether `value` looks like a YouTube video ID: letters, digits, `-`
    /// and `_` only, so a path such as `/shorts/` or `/live/` without one
    /// isn't taken for a video.
    private static func isVideoId(_ value: String) -> Bool {
        !value.isEmpty && value.count <= 64 && value.allSatisfy { character in
            character.isASCII && (character.isLetter || character.isNumber || character == "-" || character == "_")
        }
    }

    /// The link's timestamp in seconds: `t=` or `start=` in the query, or
    /// `t=` in the fragment, as plain seconds (`90`, `90s`) or `1h2m3s`.
    static func startTime(in components: URLComponents?) -> Double? {
        let queryItems = components?.queryItems ?? []
        let fragmentItems = components?.fragment.flatMap { fragment in
            URLComponents(string: "?\(fragment)")?.queryItems
        } ?? []
        let raw = Self.queryValue(for: "t", in: queryItems)
            ?? Self.queryValue(for: "start", in: queryItems)
            ?? Self.queryValue(for: "t", in: fragmentItems)
        guard let raw else { return nil }
        return Self.seconds(fromTimestamp: raw)
    }

    /// Reads `90`, `90s`, `1m30s` or `1h2m3s`; nil for anything else, and for 0.
    static func seconds(fromTimestamp raw: String) -> Double? {
        let value = raw.lowercased()
        if let seconds = Int(value) {
            return seconds > 0 ? Double(seconds) : nil
        }

        var total = 0
        var digits = ""
        var lastUnitRank = 0
        let unitRanks: [Character: (rank: Int, seconds: Int)] = ["h": (1, 3600), "m": (2, 60), "s": (3, 1)]
        for character in value {
            if character.isASCII, character.isNumber {
                digits.append(character)
            } else if let unit = unitRanks[character], let amount = Int(digits), unit.rank > lastUnitRank {
                // A link is untrusted input: a huge value must not overflow.
                let (seconds, multiplyOverflow) = amount.multipliedReportingOverflow(by: unit.seconds)
                let (sum, addOverflow) = total.addingReportingOverflow(seconds)
                guard !multiplyOverflow, !addOverflow else { return nil }
                total = sum
                lastUnitRank = unit.rank
                digits = ""
            } else {
                return nil
            }
        }
        guard digits.isEmpty, total > 0 else { return nil }
        return Double(total)
    }

    /// Parses a specto:// custom scheme URL.
    private static func parseSpectoURL(_ url: URL) -> ParsedContent? {
        guard url.scheme == "specto" else { return nil }

        let host = url.host?.lowercased() ?? ""
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []

        switch host {
        case "open":
            // specto://open?url=<a YouTube or YouTube Music link>, as the
            // Chrome extension hands links over. Only web links: a wrapped
            // specto:// link doesn't open another level down.
            guard let wrapped = Self.queryValue(for: "url", in: queryItems),
                  let wrappedURL = URL(string: wrapped),
                  let scheme = wrappedURL.scheme?.lowercased(),
                  scheme == "https" || scheme == "http"
            else { return nil }
            return self.parse(wrappedURL)

        case "play":
            // specto://play?v=videoId
            if let videoId = Self.queryValue(for: "v", in: queryItems), !videoId.isEmpty {
                return .song(videoId: videoId)
            }

        case "playlist":
            // specto://playlist?list=playlistId
            if let listId = Self.queryValue(for: "list", in: queryItems), !listId.isEmpty {
                return .playlist(id: listId)
            }

        case "album":
            // specto://album?id=albumId
            if let albumId = Self.queryValue(for: "id", in: queryItems), !albumId.isEmpty {
                return .album(id: albumId)
            }

        case "artist":
            // specto://artist?id=artistId
            if let artistId = Self.queryValue(for: "id", in: queryItems), !artistId.isEmpty {
                return .artist(id: artistId)
            }

        default:
            break
        }

        return nil
    }

    /// Parses a music.youtube.com URL.
    private static func parseYouTubeMusicURL(_ url: URL) -> ParsedContent? {
        let components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let queryItems = components?.queryItems ?? []
        let path = url.path
        let pathLower = path.lowercased()

        // /watch?v=videoId - Play song
        if pathLower == "/watch" || pathLower.hasPrefix("/watch") {
            if let videoId = Self.queryValue(for: "v", in: queryItems), !videoId.isEmpty {
                return .song(videoId: videoId)
            }
        }

        // /playlist?list=playlistId - Open playlist
        if pathLower == "/playlist" || pathLower.hasPrefix("/playlist") {
            if let listId = Self.queryValue(for: "list", in: queryItems), !listId.isEmpty {
                return .playlist(id: listId)
            }
        }

        // /browse/XXX - Album, Playlist (VLPL prefix), or other browse content
        if pathLower.hasPrefix("/browse/") {
            // Extract browseId preserving original case
            let browseId = String(path.dropFirst("/browse/".count))
            if !browseId.isEmpty {
                // VLPL prefix indicates a playlist in browse format
                if browseId.hasPrefix("VLPL") {
                    // Convert VLPL... to PL... for playlist ID
                    let playlistId = String(browseId.dropFirst(2))
                    return .playlist(id: playlistId)
                }
                // MPRE or OLAK prefix indicates an album
                if browseId.hasPrefix("MPRE") || browseId.hasPrefix("OLAK") {
                    return .album(id: browseId)
                }
                // Artist browse IDs can be channel IDs ("UC...") or library artist IDs ("MPLAUC...")
                if Artist.isNavigableId(browseId) {
                    return .artist(id: browseId)
                }
                // Other browse IDs could be albums or playlists
                // Default to treating as album since it's under /browse
                return .album(id: browseId)
            }
        }

        // /channel/UCxxx - Open artist
        if pathLower.hasPrefix("/channel/") {
            // Extract channelId preserving original case
            let channelId = String(path.dropFirst("/channel/".count))
            if !channelId.isEmpty {
                return .artist(id: channelId)
            }
        }

        return nil
    }

    /// Gets a query parameter value.
    private static func queryValue(for name: String, in items: [URLQueryItem]) -> String? {
        items.first { $0.name == name }?.value
    }
}
