import Foundation

// MARK: - ChannelUploadsFeedParser

/// Reads a channel's public uploads feed,
/// `https://www.youtube.com/feeds/videos.xml?channel_id=<id>`: an Atom feed
/// of the channel's 15 latest uploads (ADR-0071). Each `<entry>` has
/// `yt:videoId`, `yt:channelId`, `title`, `author/name`, an exact
/// `published` time, and a `link rel="alternate"` that points at
/// `/shorts/<id>` for a Short and `/watch?v=<id>` otherwise. The feed has no
/// durations, view counts the app shows, or live markers. Verified with
/// `api-explorer channel-feed`, December 2026.
enum ChannelUploadsFeedParser {
    static let atomNamespace = "http://www.w3.org/2005/Atom"
    static let youtubeNamespace = "http://www.youtube.com/xml/schemas/2015"

    /// The feed's uploads in the feed's order (newest first), or `nil` when
    /// `data` isn't an Atom feed. Entries without a video ID or a readable
    /// publish time are left out.
    static func uploads(from data: Data) -> [YouTubeChannelUpload]? {
        let reader = Reader()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = reader
        guard parser.parse(), reader.sawFeed else { return nil }
        return reader.uploads
    }

    /// Whether `value` looks like a YouTube video ID.
    static func isVideoID(_ value: String) -> Bool {
        value.count == 11 && value.unicodeScalars.allSatisfy { Self.idCharacters.contains($0) }
    }

    /// Whether `value` looks like a channel ID (`UC` and 22 ID characters).
    static func isChannelID(_ value: String) -> Bool {
        value.count == 24 && value.hasPrefix("UC")
            && value.unicodeScalars.allSatisfy { Self.idCharacters.contains($0) }
    }

    private static let idCharacters = CharacterSet(
        charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_"
    )

    static func date(from text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        if let date = formatter.date(from: text) {
            return date
        }
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: text)
    }

    // MARK: Reader

    private final class Reader: NSObject, XMLParserDelegate {
        private struct Entry {
            var videoId: String?
            var channelId: String?
            var title: String?
            var authorName: String?
            var published: Date?
            var isShort = false
        }

        private(set) var uploads: [YouTubeChannelUpload] = []
        private(set) var sawFeed = false
        private var entry: Entry?
        private var inAuthor = false
        private var text = ""

        func parser(
            _: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName _: String?,
            attributes: [String: String] = [:]
        ) {
            self.text = ""
            let namespace = namespaceURI ?? ""
            switch (namespace, elementName) {
            case (ChannelUploadsFeedParser.atomNamespace, "feed"):
                self.sawFeed = true
            case (ChannelUploadsFeedParser.atomNamespace, "entry"):
                self.entry = Entry()
            case (ChannelUploadsFeedParser.atomNamespace, "author"):
                self.inAuthor = true
            case (ChannelUploadsFeedParser.atomNamespace, "link") where attributes["rel"] == "alternate":
                if let href = attributes["href"], let url = URL(string: href), url.path.hasPrefix("/shorts/") {
                    self.entry?.isShort = true
                }
            default:
                break
            }
        }

        func parser(_: XMLParser, foundCharacters string: String) {
            guard self.entry != nil else { return }
            self.text += string
        }

        func parser(
            _: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName _: String?
        ) {
            let value = self.text.trimmingCharacters(in: .whitespacesAndNewlines)
            self.text = ""
            let namespace = namespaceURI ?? ""
            if namespace == ChannelUploadsFeedParser.atomNamespace, elementName == "author" {
                self.inAuthor = false
                return
            }
            guard self.entry != nil else { return }
            switch (namespace, elementName) {
            case (ChannelUploadsFeedParser.youtubeNamespace, "videoId"):
                self.entry?.videoId = value
            case (ChannelUploadsFeedParser.youtubeNamespace, "channelId"):
                self.entry?.channelId = value
            case (ChannelUploadsFeedParser.atomNamespace, "title"):
                self.entry?.title = value
            case (ChannelUploadsFeedParser.atomNamespace, "name") where self.inAuthor:
                self.entry?.authorName = value
            case (ChannelUploadsFeedParser.atomNamespace, "published"):
                self.entry?.published = ChannelUploadsFeedParser.date(from: value)
            case (ChannelUploadsFeedParser.atomNamespace, "entry"):
                if let upload = self.entry.flatMap(Self.upload(from:)) {
                    self.uploads.append(upload)
                }
                self.entry = nil
            default:
                break
            }
        }

        private static func upload(from entry: Entry) -> YouTubeChannelUpload? {
            guard let videoId = entry.videoId, ChannelUploadsFeedParser.isVideoID(videoId),
                  let published = entry.published
            else { return nil }
            let channelId = entry.channelId.flatMap { ChannelUploadsFeedParser.isChannelID($0) ? $0 : nil }
            let title = entry.title.flatMap { $0.isEmpty ? nil : $0 } ?? videoId
            let video = YouTubeVideo(
                videoId: videoId,
                title: title,
                channelName: entry.authorName.flatMap { $0.isEmpty ? nil : $0 },
                channelId: channelId,
                thumbnailURL: GuestVideo.thumbnailURL(videoId: videoId),
                isShort: entry.isShort
            )
            return YouTubeChannelUpload(video: video, publishedAt: published)
        }
    }
}
