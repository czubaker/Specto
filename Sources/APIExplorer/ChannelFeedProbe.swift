import Foundation

// MARK: - Channel feed probe

/// `channel-feed <channelId>`: reads a channel's public uploads feed
/// (`/feeds/videos.xml`), which the Guest's subscriptions feed is built from
/// (ADR-0071). It goes out without cookies, as the app's request does, and
/// prints each entry's video ID, publish time, and whether it is a Short.
func exploreChannelFeed(channelId: String) async {
    print("📰 Uploads feed for \(channelId)")
    var components = URLComponents(string: "https://www.youtube.com/feeds/videos.xml")
    components?.queryItems = [URLQueryItem(name: "channel_id", value: channelId)]
    guard let url = components?.url else {
        print("❌ Not a channel ID")
        return
    }
    let configuration = URLSessionConfiguration.ephemeral
    configuration.httpCookieStorage = nil
    configuration.httpShouldSetCookies = false
    let session = URLSession(configuration: configuration)
    do {
        let (data, response) = try await session.data(from: url)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        print("   HTTP \(status), \(data.count) bytes")
        let reader = ChannelFeedReader()
        let parser = XMLParser(data: data)
        parser.delegate = reader
        guard parser.parse() else {
            print("   ❌ Not an XML feed")
            return
        }
        print("   \(reader.entries.count) entries (\(reader.entries.count { $0.isShort }) Shorts)")
        for entry in reader.entries {
            let kind = entry.isShort ? "short" : "video"
            print("   • \(entry.videoId)  \(entry.published)  \(kind)  views=\(entry.views ?? "?")  \(entry.title.prefix(50))")
        }
    } catch {
        print("❌ \(error.localizedDescription)")
    }
}

// MARK: - ChannelFeedReader

private final class ChannelFeedReader: NSObject, XMLParserDelegate {
    struct Entry {
        var videoId = ""
        var title = ""
        var published = ""
        var isShort = false
        var views: String?
    }

    private(set) var entries: [Entry] = []
    private var current: Entry?
    private var text = ""

    func parser(
        _: XMLParser,
        didStartElement elementName: String,
        namespaceURI _: String?,
        qualifiedName _: String?,
        attributes: [String: String] = [:]
    ) {
        self.text = ""
        switch elementName {
        case "entry":
            self.current = Entry()
        case "link" where attributes["rel"] == "alternate":
            if attributes["href"]?.contains("/shorts/") == true {
                self.current?.isShort = true
            }
        case "media:statistics":
            self.current?.views = attributes["views"]
        default:
            break
        }
    }

    func parser(_: XMLParser, foundCharacters string: String) {
        self.text += string
    }

    func parser(_: XMLParser, didEndElement elementName: String, namespaceURI _: String?, qualifiedName _: String?) {
        let value = self.text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch elementName {
        case "yt:videoId":
            self.current?.videoId = value
        case "title" where self.current != nil:
            self.current?.title = value
        case "published" where self.current != nil:
            self.current?.published = value
        case "entry":
            if let current {
                self.entries.append(current)
            }
            self.current = nil
        default:
            break
        }
    }
}
