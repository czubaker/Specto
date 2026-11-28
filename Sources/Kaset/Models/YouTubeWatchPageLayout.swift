import Foundation

// MARK: - YouTubeWatchPageElement

/// A part of the YouTube watch page that can be hidden.
enum YouTubeWatchPageElement: String, CaseIterable, Identifiable {
    case title
    case views
    case date
    case channel
    case subscriberCount
    case subscribeButton
    case videoDescription
    case summary
    case chapters
    case comments
    case related
    case liveChat
    case lyrics

    var id: String {
        self.rawValue
    }

    var title: String {
        switch self {
        case .title: String(localized: "Video Title")
        case .views: String(localized: "Views")
        case .date: String(localized: "Upload Date")
        case .channel: String(localized: "Channel Avatar and Name")
        case .subscriberCount: String(localized: "Subscribers")
        case .subscribeButton: String(localized: "Subscribe Button")
        case .videoDescription: String(localized: "Description")
        case .summary: String(localized: "Summary (Apple Intelligence)")
        case .chapters: String(localized: "Chapters")
        case .comments: String(localized: "Comments")
        case .related: String(localized: "Related Videos")
        case .liveChat: String(localized: "Live Chat")
        case .lyrics: String(localized: "Lyrics")
        }
    }

    /// The parts under the video, in page order; Related Videos sits beside it.
    static let belowVideo: [Self] = [
        .title, .views, .date, .channel, .subscriberCount, .subscribeButton, .videoDescription, .summary, .chapters,
        .comments,
    ]
}

// MARK: - YouTubeWatchPageLayout

/// Which parts of the YouTube watch page show. Everything shows until the user
/// hides it, and an element added in a later version shows too.
struct YouTubeWatchPageLayout: Equatable {
    var hiddenElements: Set<YouTubeWatchPageElement> = []
    /// Hide what the player bar already shows, such as the Subscribe button
    /// once it's on the bar.
    var hidesPlayerBarItems = false
    /// Hide what the window toolbar already shows, such as the video's title
    /// once its details are there.
    var hidesToolbarItems = false

    static let standard = Self()

    /// Whether `element` shows, given what the YouTube player bar and the
    /// window toolbar (both laid out by `playerBar`) show.
    func shows(
        _ element: YouTubeWatchPageElement,
        playerBar: PlayerBarConfiguration<YouTubePlayerBarItem>,
        details: YouTubePlayerBarDetails
    ) -> Bool {
        guard !self.hiddenElements.contains(element) else { return false }
        if self.hidesPlayerBarItems, Self.playerBarShows(element, playerBar: playerBar, details: details) {
            return false
        }
        if self.hidesToolbarItems, Self.toolbarShows(element, playerBar: playerBar, details: details) {
            return false
        }
        return true
    }

    /// Whether the player bar shows `element`, wherever it sits on the bar.
    static func playerBarShows(
        _ element: YouTubeWatchPageElement,
        playerBar: PlayerBarConfiguration<YouTubePlayerBarItem>,
        details: YouTubePlayerBarDetails
    ) -> Bool {
        self.shows(element, in: PlayerBarArea.barAreas, of: playerBar, details: details)
    }

    /// Whether the window toolbar shows `element`.
    static func toolbarShows(
        _ element: YouTubeWatchPageElement,
        playerBar: PlayerBarConfiguration<YouTubePlayerBarItem>,
        details: YouTubePlayerBarDetails
    ) -> Bool {
        self.shows(element, in: [.toolbar], of: playerBar, details: details)
    }

    private static func shows(
        _ element: YouTubeWatchPageElement,
        in areas: [PlayerBarArea],
        of layout: PlayerBarConfiguration<YouTubePlayerBarItem>,
        details: YouTubePlayerBarDetails
    ) -> Bool {
        let items = Set(areas.flatMap { layout.items(in: $0) })
        let fields = details.fields(on: layout, in: areas)
        switch element {
        case .title:
            return fields.contains(.title)
        case .views:
            return fields.contains(.views) || fields.contains(.viewsAndDate)
        case .date:
            return fields.contains(.date) || fields.contains(.viewsAndDate)
        case .channel:
            return items.contains(.channelAvatar) || items.contains(.channelInfo) || fields.contains(.channel)
        case .subscriberCount:
            return fields.contains(.subscribers)
        case .subscribeButton:
            return items.contains(.subscribe) || items.contains(.subscribeIcon)
        case .videoDescription, .summary, .chapters, .comments, .related, .liveChat, .lyrics:
            return false
        }
    }
}

// MARK: Codable

extension YouTubeWatchPageLayout: Codable {
    private enum CodingKeys: String, CodingKey {
        case hiddenElements
        case hidesPlayerBarItems
        case hidesToolbarItems
    }

    /// Unknown elements (from another version) are dropped.
    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let hidden = try container.decodeIfPresent([String].self, forKey: .hiddenElements) ?? []
        self.hiddenElements = Set(hidden.compactMap(YouTubeWatchPageElement.init(rawValue:)))
        self.hidesPlayerBarItems = try container.decodeIfPresent(Bool.self, forKey: .hidesPlayerBarItems) ?? false
        self.hidesToolbarItems = try container.decodeIfPresent(Bool.self, forKey: .hidesToolbarItems) ?? false
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.hiddenElements.map(\.rawValue).sorted(), forKey: .hiddenElements)
        try container.encode(self.hidesPlayerBarItems, forKey: .hidesPlayerBarItems)
        try container.encode(self.hidesToolbarItems, forKey: .hidesToolbarItems)
    }
}
