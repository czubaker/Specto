import Foundation

// MARK: - ChannelTabParser

/// Parses a channel page's tabs and the pages of one tab: a browse of the
/// channel with the tab's params, then its continuations. Verified against
/// api-explorer captures in November 2026 (see docs/api-discovery.md).
enum ChannelTabParser {
    /// The tabs Specto can show, from any browse response of the channel.
    /// Kinds come from each tab's URL (`/videos`, `/streams`, …), since titles
    /// are localized.
    static func tabs(from data: [String: Any]) -> [YouTubeChannelTab] {
        self.tabRenderers(in: data).compactMap { renderer in
            guard let endpoint = renderer["endpoint"] as? [String: Any],
                  let params = (endpoint["browseEndpoint"] as? [String: Any])?["params"] as? String,
                  let title = renderer["title"] as? String ?? YouTubeItemParser.text(from: renderer["title"]),
                  let url = (
                      (endpoint["commandMetadata"] as? [String: Any])?["webCommandMetadata"] as? [String: Any]
                  )?["url"] as? String,
                  let kind = Self.kind(forURL: url)
            else { return nil }
            return YouTubeChannelTab(kind: kind, title: title, params: params)
        }
    }

    /// The selected tab's page from a browse of the channel with tab params.
    static func parsePage(_ data: [String: Any]) -> YouTubeChannelTabPage {
        let content = Self.tabRenderers(in: data).first { $0["selected"] as? Bool == true }?["content"] ?? data
        var page = Self.collect(in: content as Any)
        page.sortOptions = Self.sortOptions(in: content as Any)
        page.filterOptions = Self.filterOptions(in: content as Any)
        return page
    }

    /// A continuation of a tab: the next page (`appendContinuationItemsAction`)
    /// or a sort's reload (`reloadContinuationItemsCommand`, whose first
    /// action brings the sort chips with the new selection).
    static func parseContinuation(_ data: [String: Any]) -> YouTubeChannelTabPage {
        let actions = data["onResponseReceivedActions"] as? [[String: Any]] ?? []
        var items: [Any] = []
        for action in actions {
            let command = action["appendContinuationItemsAction"] as? [String: Any]
                ?? action["reloadContinuationItemsCommand"] as? [String: Any]
            items.append(contentsOf: command?["continuationItems"] as? [Any] ?? [])
        }
        var page = Self.collect(in: items)
        page.sortOptions = Self.sortOptions(in: items)
        page.filterOptions = Self.filterOptions(in: items)
        return page
    }

    // MARK: Pieces

    static func kind(forURL url: String) -> YouTubeChannelTab.Kind? {
        switch url.split(separator: "/").last.map(String.init) {
        case "featured": .home
        case "videos": .videos
        case "shorts": .shorts
        case "streams": .live
        case "playlists", "podcasts", "releases", "courses": .playlists
        default: nil
        }
    }

    /// Latest / Popular / Oldest, from the grid header's chip bar (the
    /// `chipBarViewModel` YouTube serves now, or the older
    /// `feedFilterChipBarRenderer`).
    ///
    /// The bar has a chip for each sort, or, on a channel that also offers
    /// filters, one drop-down chip named after the sort in use, whose sheet
    /// lists them all (verified with api-explorer on a channel with
    /// memberships, December 2026).
    static func sortOptions(in value: Any) -> [YouTubeChannelSortOption] {
        if let bar = ResponseTreeSearch.firstDictionary(named: "chipBarViewModel", in: value) {
            let chips = Self.chips(of: bar)
            if let sorts = chips.lazy.map(Self.sheetItems(of:)).first(where: { !$0.isEmpty }) {
                return sorts.compactMap { item in
                    guard let title = (item["title"] as? [String: Any])?["content"] as? String else { return nil }
                    return YouTubeChannelSortOption(
                        title: title,
                        continuation: Self.continuationToken(in: item["rendererContext"]),
                        isSelected: item["isSelected"] as? Bool == true
                    )
                }
            }
            return chips.compactMap { chip in
                guard let title = chip["text"] as? String else { return nil }
                return YouTubeChannelSortOption(
                    title: title,
                    continuation: Self.continuationToken(ofChip: chip),
                    isSelected: chip["selected"] as? Bool == true
                )
            }
        }
        if let bar = ResponseTreeSearch.firstDictionary(named: "feedFilterChipBarRenderer", in: value) {
            return (bar["contents"] as? [[String: Any]] ?? []).compactMap { entry in
                guard let chip = entry["chipCloudChipRenderer"] as? [String: Any],
                      let title = YouTubeItemParser.text(from: chip["text"])
                else { return nil }
                let token = (
                    (chip["navigationEndpoint"] as? [String: Any])?["continuationCommand"] as? [String: Any]
                )?["token"] as? String
                return YouTubeChannelSortOption(title: title, continuation: token, isSelected: chip["isSelected"] as? Bool == true)
            }
        }
        return []
    }

    /// Members only / Public: the chips that stand beside the sorts'
    /// drop-down. A bar without a drop-down has only sorts.
    static func filterOptions(in value: Any) -> [YouTubeChannelFilterOption] {
        guard let bar = ResponseTreeSearch.firstDictionary(named: "chipBarViewModel", in: value) else { return [] }
        let chips = Self.chips(of: bar)
        guard chips.contains(where: { !Self.sheetItems(of: $0).isEmpty }) else { return [] }
        return chips.compactMap { chip in
            guard Self.sheetItems(of: chip).isEmpty, let title = chip["text"] as? String else { return nil }
            return YouTubeChannelFilterOption(
                title: title,
                continuation: Self.continuationToken(ofChip: chip),
                isSelected: chip["selected"] as? Bool == true
            )
        }
    }

    private static func chips(of bar: [String: Any]) -> [[String: Any]] {
        (bar["chips"] as? [[String: Any]] ?? []).compactMap { $0["chipViewModel"] as? [String: Any] }
    }

    /// What a drop-down chip's sheet lists; nothing for a chip that is tapped.
    private static func sheetItems(of chip: [String: Any]) -> [[String: Any]] {
        guard let sheet = ((chip["tapCommand"] as? [String: Any])?["innertubeCommand"] as? [String: Any])?[
            "showSheetCommand"
        ] else { return [] }
        return ResponseTreeSearch.dictionaries(named: "listItemViewModel", in: sheet)
    }

    private static func continuationToken(ofChip chip: [String: Any]) -> String? {
        (
            ((chip["tapCommand"] as? [String: Any])?["innertubeCommand"] as? [String: Any])?[
                "continuationCommand"
            ] as? [String: Any]
        )?["token"] as? String
    }

    /// A sheet item's token sits a few commands deep
    /// (`onTap.innertubeCommand.commandExecutorCommand.commands[]`).
    private static func continuationToken(in value: Any?) -> String? {
        guard let value else { return nil }
        return ResponseTreeSearch.firstDictionary(named: "continuationCommand", in: value)?["token"] as? String
    }

    private static func collect(in value: Any) -> YouTubeChannelTabPage {
        var videos: [YouTubeVideo] = []
        var shorts: [YouTubeVideo] = []
        var continuation: String?
        YouTubeFeedParser.collect(in: value, videos: &videos, shorts: &shorts, continuation: &continuation)
        let playlists: [YouTubePlaylist] = if let dict = value as? [String: Any] {
            YouTubeFeedParser.collectPlaylists(dict)
        } else {
            YouTubeFeedParser.collectPlaylists(["items": value])
        }
        return YouTubeChannelTabPage(
            videos: YouTubeFeedParser.deduplicate(videos),
            shorts: YouTubeFeedParser.deduplicate(shorts),
            playlists: playlists,
            continuation: continuation
        )
    }

    private static func tabRenderers(in data: [String: Any]) -> [[String: Any]] {
        let tabs = (
            (data["contents"] as? [String: Any])?["twoColumnBrowseResultsRenderer"] as? [String: Any]
        )?["tabs"] as? [[String: Any]] ?? []
        return tabs.compactMap { $0["tabRenderer"] as? [String: Any] }
    }
}
