import Foundation

/// Parses YouTube channel pages (`browse` with a `UC…` browse ID).
///
/// Channel metadata comes from `metadata.channelMetadataRenderer` (stable
/// across header redesigns); landing-tab videos are collected recursively.
enum ChannelPageParser {
    static func parse(_ data: [String: Any], channelId fallbackChannelId: String) -> YouTubeChannelDetail? {
        let metadata = (data["metadata"] as? [String: Any])?["channelMetadataRenderer"]
            as? [String: Any]

        let channelId = metadata?["externalId"] as? String ?? fallbackChannelId
        guard let name = metadata?["title"] as? String else {
            return nil
        }

        let channel = YouTubeChannel(
            channelId: channelId,
            name: name,
            handle: Self.handle(fromVanityURL: metadata?["vanityChannelUrl"] as? String),
            subscriberCountText: Self.subscriberCountText(of: data),
            descriptionSnippet: metadata?["description"] as? String,
            thumbnailURL: YouTubeItemParser.thumbnailURL(fromThumbnail: metadata?["avatar"])
        )

        var videos: [YouTubeVideo] = []
        var continuation: String?
        if let contents = data["contents"] {
            YouTubeFeedParser.collect(
                in: contents,
                videos: &videos,
                continuation: &continuation
            )
        }

        return YouTubeChannelDetail(
            channel: channel,
            videos: YouTubeFeedParser.deduplicate(videos),
            tabs: ChannelTabParser.tabs(from: data),
            header: Self.header(of: data)
        )
    }

    // MARK: - Header

    /// The header's `pageHeaderRenderer.content.pageHeaderViewModel`: banner,
    /// verified mark, metadata rows, description preview, first link, and
    /// the About panel's token (verified with api-explorer, November 2026).
    static func header(of data: [String: Any]) -> YouTubeChannelHeader {
        let viewModel = (
            ((data["header"] as? [String: Any])?["pageHeaderRenderer"] as? [String: Any])?["content"]
                as? [String: Any]
        )?["pageHeaderViewModel"] as? [String: Any]
        guard let viewModel else { return YouTubeChannelHeader() }

        var header = YouTubeChannelHeader()
        let bannerImage = ((viewModel["banner"] as? [String: Any])?["imageBannerViewModel"] as? [String: Any])?["image"]
        if let sources = (bannerImage as? [String: Any])?["sources"] as? [[String: Any]] {
            header.bannerURL = YouTubeItemParser.bestSourceURL(from: sources)
        }
        header.verification = Self.verification(of: viewModel["title"])

        let metadataRows = (
            (viewModel["metadata"] as? [String: Any])?["contentMetadataViewModel"] as? [String: Any]
        )?["metadataRows"] as? [[String: Any]] ?? []
        header.metadataParts = metadataRows
            .flatMap { $0["metadataParts"] as? [[String: Any]] ?? [] }
            .compactMap { YouTubeItemParser.text(from: $0["text"])?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let description = (viewModel["description"] as? [String: Any])?["descriptionPreviewViewModel"]
            as? [String: Any]
        header.descriptionPreview = YouTubeItemParser.text(from: description?["description"])?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        header.descriptionMoreText = YouTubeItemParser.text(from: description?["truncationText"])
        header.aboutContinuation = Self.firstContinuationToken(in: description?["rendererContext"] as Any)

        let attribution = (viewModel["attribution"] as? [String: Any])?["attributionViewModel"] as? [String: Any]
        if let text = attribution?["text"] as? [String: Any] {
            header.primaryLink = Self.link(fromCommandText: text, title: YouTubeItemParser.text(from: text))
        }
        if let suffix = attribution?["suffix"] as? [String: Any] {
            header.moreLinksText = YouTubeItemParser.text(from: suffix)?.trimmingCharacters(in: .whitespaces)
            header.aboutContinuation = header.aboutContinuation ?? Self.firstContinuationToken(in: suffix)
        }
        return header
    }

    // MARK: - About

    /// The About panel, from browsing the header's `aboutContinuation`:
    /// `appendContinuationItemsAction` → `aboutChannelRenderer.metadata
    /// .aboutChannelViewModel` (verified with api-explorer, November 2026).
    static func about(_ data: [String: Any]) -> YouTubeChannelAbout? {
        guard let viewModel = firstDictionary(named: "aboutChannelViewModel", in: data) else { return nil }

        var about = YouTubeChannelAbout()
        about.description = (viewModel["description"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        about.links = (viewModel["links"] as? [[String: Any]] ?? []).compactMap { entry in
            guard let link = entry["channelExternalLinkViewModel"] as? [String: Any],
                  let linkText = link["link"] as? [String: Any]
            else { return nil }
            let displayURL = YouTubeItemParser.text(from: linkText)
            let title = YouTubeItemParser.text(from: link["title"]) ?? displayURL
            return Self.link(fromCommandText: linkText, title: title, displayURL: displayURL)
        }
        about.stats = [
            YouTubeItemParser.text(from: viewModel["subscriberCountText"]),
            YouTubeItemParser.text(from: viewModel["videoCountText"]),
            YouTubeItemParser.text(from: viewModel["viewCountText"]),
            YouTubeItemParser.text(from: viewModel["joinedDateText"]),
            YouTubeItemParser.text(from: viewModel["country"]),
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .filter { !$0.isEmpty }
        about.channelURL = viewModel["displayCanonicalChannelUrl"] as? String
        about.descriptionLabel = YouTubeItemParser.text(from: viewModel["descriptionLabel"])
        about.linksLabel = YouTubeItemParser.text(from: viewModel["customLinksLabel"])
        about.moreInfoLabel = YouTubeItemParser.text(from: viewModel["additionalInfoLabel"])
        return about
    }

    private static func firstDictionary(named key: String, in value: Any) -> [String: Any]? {
        if let dict = value as? [String: Any] {
            if let found = dict[key] as? [String: Any] {
                return found
            }
            for nested in dict.values {
                if let found = Self.firstDictionary(named: key, in: nested) {
                    return found
                }
            }
        } else if let array = value as? [Any] {
            for element in array {
                if let found = Self.firstDictionary(named: key, in: element) {
                    return found
                }
            }
        }
        return nil
    }

    /// The title's verification mark: an attachment on its
    /// `dynamicTextViewModel`, the check for a verified channel or the note
    /// for an official artist channel.
    private static func verification(of title: Any?) -> YouTubeChannelHeader.Verification {
        let text = ((title as? [String: Any])?["dynamicTextViewModel"] as? [String: Any])?["text"] as? [String: Any]
        let attachments = text?["attachmentRuns"] as? [[String: Any]] ?? []
        if attachments.contains(where: { Self.containsImageName($0, in: ["AUDIO_BADGE"]) }) {
            return .artist
        }
        if attachments.contains(where: { Self.containsImageName($0, in: ["CHECK_CIRCLE_FILLED", "CHECK_CIRCLE_THICK"]) }) {
            return .verified
        }
        return .none
    }

    private static func containsImageName(_ value: Any, in names: Set<String>) -> Bool {
        if let dict = value as? [String: Any] {
            if let name = dict["imageName"] as? String, names.contains(name) {
                return true
            }
            return dict.values.contains { Self.containsImageName($0, in: names) }
        }
        if let array = value as? [Any] {
            return array.contains { Self.containsImageName($0, in: names) }
        }
        return false
    }

    /// A link from a text whose first command run opens it: the header's
    /// attribution, or an About panel link.
    private static func link(fromCommandText text: [String: Any], title: String?, displayURL: String? = nil) -> YouTubeChannelLink? {
        guard let title = title?.trimmingCharacters(in: .whitespacesAndNewlines),
              !title.isEmpty,
              let run = (text["commandRuns"] as? [[String: Any]])?.first,
              let command = (run["onTap"] as? [String: Any])?["innertubeCommand"] as? [String: Any],
              let url = destinationURL(of: command)
        else { return nil }
        return YouTubeChannelLink(title: title, displayURL: displayURL, url: url)
    }

    /// Where a `urlEndpoint` leads. YouTube routes outside links through
    /// `youtube.com/redirect?…&q=<destination>`; the destination is opened
    /// directly. Only web addresses are kept.
    static func destinationURL(of command: [String: Any]) -> URL? {
        guard let raw = (command["urlEndpoint"] as? [String: Any])?["url"] as? String
            ?? ((command["commandMetadata"] as? [String: Any])?["webCommandMetadata"] as? [String: Any])?["url"]
            as? String,
            var url = URL(string: raw.hasPrefix("/") ? "https://www.youtube.com\(raw)" : raw)
        else { return nil }
        if url.host()?.hasSuffix("youtube.com") == true, url.path() == "/redirect",
           let destination = URLComponents(url: url, resolvingAgainstBaseURL: false)?
           .queryItems?.first(where: { $0.name == "q" })?.value,
           let destinationURL = URL(string: destination)
        {
            url = destinationURL
        }
        guard let scheme = url.scheme?.lowercased(), scheme == "https" || scheme == "http" else { return nil }
        return url
    }

    /// The first `continuationCommand.token` inside `value`.
    static func firstContinuationToken(in value: Any) -> String? {
        if let dict = value as? [String: Any] {
            if let token = (dict["continuationCommand"] as? [String: Any])?["token"] as? String {
                return token
            }
            for nested in dict.values {
                if let token = Self.firstContinuationToken(in: nested) {
                    return token
                }
            }
        } else if let array = value as? [Any] {
            for element in array {
                if let token = Self.firstContinuationToken(in: element) {
                    return token
                }
            }
        }
        return nil
    }

    // MARK: - Private

    /// Extracts "@handle" from "http://www.youtube.com/@handle".
    private static func handle(fromVanityURL url: String?) -> String? {
        guard let last = url?.split(separator: "/").last, last.hasPrefix("@") else {
            return nil
        }
        return String(last)
    }

    /// Best-effort subscriber count from the page header
    /// (e.g. "20.8M subscribers" somewhere in `header`).
    private static func subscriberCountText(of data: [String: Any]) -> String? {
        guard let header = data["header"] else { return nil }
        return Self.firstText(in: header) { $0.localizedCaseInsensitiveContains("subscriber") }
    }

    /// Depth-first search for the first metadata text matching a predicate.
    private static func firstText(
        in value: Any,
        where predicate: (String) -> Bool
    ) -> String? {
        if let dict = value as? [String: Any] {
            for key in ["content", "simpleText", "text"] {
                if let text = dict[key] as? String, predicate(text) {
                    return text
                }
            }
            for nested in dict.values {
                if let found = firstText(in: nested, where: predicate) {
                    return found
                }
            }
        } else if let array = value as? [Any] {
            for element in array {
                if let found = Self.firstText(in: element, where: predicate) {
                    return found
                }
            }
        }
        return nil
    }
}
