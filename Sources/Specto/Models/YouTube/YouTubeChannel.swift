import Foundation

// MARK: - YouTubeChannel

/// A YouTube channel as it appears in search results and on watch pages.
struct YouTubeChannel: Identifiable, Hashable {
    let channelId: String
    let name: String
    /// Channel handle, e.g. "@veritasium".
    let handle: String?
    /// Display subscriber count, e.g. "20.8M subscribers".
    let subscriberCountText: String?
    let descriptionSnippet: String?
    let thumbnailURL: URL?

    var id: String {
        self.channelId
    }

    init(
        channelId: String,
        name: String,
        handle: String? = nil,
        subscriberCountText: String? = nil,
        descriptionSnippet: String? = nil,
        thumbnailURL: URL? = nil
    ) {
        self.channelId = channelId
        self.name = name
        self.handle = handle
        self.subscriberCountText = subscriberCountText
        self.descriptionSnippet = descriptionSnippet
        self.thumbnailURL = thumbnailURL
    }
}

// MARK: - YouTubeChannelDetail

/// A channel page: metadata plus the videos visible on the landing tab.
struct YouTubeChannelDetail: Hashable {
    let channel: YouTubeChannel
    let videos: [YouTubeVideo]
    /// The channel's tabs Specto can show (Home, Videos, Shorts, Live,
    /// Playlists), in the channel's order.
    var tabs: [YouTubeChannelTab] = []
    /// What the page's header shows beyond the channel itself.
    var header = YouTubeChannelHeader()
}

// MARK: - YouTubeChannelHeader

/// A channel page's header as youtube.com draws it: banner, verified mark,
/// the metadata line, the first link, and the account's subscription.
struct YouTubeChannelHeader: Hashable {
    /// The mark beside a channel's name.
    enum Verification: Hashable {
        case none
        /// The check of a verified channel.
        case verified
        /// The note of an official artist channel.
        case artist
    }

    /// The widest banner image, when the channel has one.
    var bannerURL: URL?
    var verification = Verification.none
    /// The metadata line's parts in YouTube's order and language, e.g.
    /// "@handle", "2.65M subscribers", "6K videos". A channel that hides its
    /// subscriber count has no such part.
    var metadataParts: [String] = []
    /// The description's preview, as the header cuts it.
    var descriptionPreview: String?
    /// "...more" after the preview, in the account's language.
    var descriptionMoreText: String?
    /// The first of the channel's links, shown under the description.
    var primaryLink: YouTubeChannelLink?
    /// "and 7 more links", in the account's language.
    var moreLinksText: String?
    /// Opens the About panel: the whole description, every link, and stats.
    var aboutContinuation: String?
}

// MARK: - YouTubeChannelLink

/// A link a channel lists on its page.
struct YouTubeChannelLink: Hashable, Identifiable {
    /// The link's name, e.g. "TikTok".
    let title: String
    /// The address as YouTube shows it, e.g. "tiktok.com/@channel".
    let displayURL: String?
    /// Where it leads, without YouTube's redirect page.
    let url: URL

    var id: String {
        self.url.absoluteString
    }
}

// MARK: - YouTubeChannelAbout

/// A channel's About panel: the whole description, every link, and the
/// channel's stats, each line in the account's language.
struct YouTubeChannelAbout: Hashable {
    var description: String?
    var links: [YouTubeChannelLink] = []
    /// e.g. "2,650,000 subscribers", "6,012 videos", "Joined Apr 23, 2007".
    var stats: [String] = []
    /// The channel's own URL, e.g. "www.youtube.com/@channel".
    var channelURL: String?
    /// The panel's section titles, in the account's language.
    var descriptionLabel: String?
    var linksLabel: String?
    var moreInfoLabel: String?
}

// MARK: - YouTubeChannelTab

/// A tab of a channel page, opened by browsing the channel with its params.
struct YouTubeChannelTab: Hashable, Identifiable {
    enum Kind: Hashable {
        case home
        case videos
        case shorts
        case live
        /// Playlists, and the playlist-like Podcasts, Releases, and Courses.
        case playlists
    }

    let kind: Kind
    /// The tab's name as YouTube shows it, in the account's language.
    let title: String
    let params: String

    var id: String {
        self.params
    }
}

// MARK: - YouTubeChannelSortOption

/// A sort a channel tab offers, such as Latest, Popular, or Oldest. Picking
/// one reloads the tab through its continuation.
struct YouTubeChannelSortOption: Hashable, Identifiable {
    let title: String
    let continuation: String?
    let isSelected: Bool

    var id: String {
        self.title
    }
}

// MARK: - YouTubeChannelFilterOption

/// A filter a channel tab offers beside its sorts, such as Members only or
/// Public. Picking one reloads the tab through its continuation; picking the
/// selected one takes the filter off again.
struct YouTubeChannelFilterOption: Hashable, Identifiable {
    let title: String
    let continuation: String?
    let isSelected: Bool

    var id: String {
        self.title
    }
}

// MARK: - YouTubeChannelTabPage

/// A page of a channel tab: its videos, Shorts, or playlists, the sorts and
/// filters it offers, and the token for the next page.
struct YouTubeChannelTabPage: Hashable {
    var videos: [YouTubeVideo] = []
    var shorts: [YouTubeVideo] = []
    var playlists: [YouTubePlaylist] = []
    var sortOptions: [YouTubeChannelSortOption] = []
    var filterOptions: [YouTubeChannelFilterOption] = []
    var continuation: String?
}
