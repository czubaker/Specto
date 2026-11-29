import Foundation

// MARK: - TabBarTab

/// A section the main window's toolbar can show as a tab. Search is a
/// section but not a tab: it has a toolbar button of its own.
protocol TabBarTab: Hashable, CaseIterable, Identifiable, Sendable where ID == String {
    /// The tab's name in the toolbar and its menus.
    var displayName: String { get }
    /// Symbol for the tab in the customization sheet and the menus.
    var icon: String { get }
    /// Every tab, in the bar's standard order.
    static var standardOrder: [Self] { get }
    /// The tabs the bar leaves out until the user adds them.
    static var standardHidden: Set<Self> { get }
    /// The tab that stays when every other one is gone, so the bar is never
    /// empty.
    static var fallback: Self { get }
}

extension TabBarTab {
    /// The tab with a stored ID, if this version still has it.
    static func tab(id: String) -> Self? {
        self.standardOrder.first { $0.id == id }
    }
}

// MARK: - TabBarLayout

/// Which tabs the toolbar shows for one source, and in what order: the user
/// turns them on and off in the account menu (Tabs in Bar) and orders them
/// in the customization sheet's Tabs page. One tab always stays.
///
/// Persisted as tab IDs, with every tab the saving version knew, so a tab a
/// later version adds starts the way it does by default (visible unless it's
/// one of `standardHidden`) rather than looking hidden by the user, and goes
/// to the end. An unknown ID is dropped.
struct TabBarLayout<Tab: TabBarTab>: Equatable, Sendable {
    /// Every tab, shown or not, in the user's order.
    private(set) var order: [Tab]
    private(set) var hidden: Set<Tab>

    static var standard: Self {
        Self(order: Tab.standardOrder, hidden: Tab.standardHidden)
    }

    /// Keeps each tab once, adds the ones `order` lacks at the end, and
    /// shows the fallback tab when nothing else would show.
    init(order: [Tab], hidden: Set<Tab>) {
        var seen = Set<Tab>()
        var tabs = order.filter { Tab.standardOrder.contains($0) && seen.insert($0).inserted }
        tabs += Tab.standardOrder.filter { !seen.contains($0) }
        self.order = tabs
        self.hidden = hidden.intersection(tabs)
        if self.visibleTabs.isEmpty {
            self.hidden.remove(Tab.fallback)
        }
    }

    /// The tabs the bar shows, in order.
    var visibleTabs: [Tab] {
        self.order.filter { !self.hidden.contains($0) }
    }

    func isVisible(_ tab: Tab) -> Bool {
        !self.hidden.contains(tab)
    }

    /// Whether `tab` may be turned off: the last visible tab stays.
    func canHide(_ tab: Tab) -> Bool {
        self.isVisible(tab) && self.visibleTabs.count > 1
    }

    /// Shows or hides `tab`. Returns false, changing nothing, for the last
    /// visible tab.
    @discardableResult
    mutating func setVisible(_ isVisible: Bool, for tab: Tab) -> Bool {
        if isVisible {
            return self.hidden.remove(tab) != nil
        }
        guard self.canHide(tab) else { return false }
        self.hidden.insert(tab)
        return true
    }

    /// Moves the tabs at `source` to before `destination`, as a list's
    /// reordering reports it.
    mutating func move(fromOffsets source: IndexSet, toOffset destination: Int) {
        let moving = source.filter { self.order.indices.contains($0) }.map { self.order[$0] }
        guard !moving.isEmpty else { return }
        let target = min(max(destination, 0), self.order.count)
        // Taking the moved tabs out shifts the target left by those before it.
        let insertion = target - source.count(where: { $0 < target })
        var remaining = self.order.enumerated().filter { !source.contains($0.offset) }.map(\.element)
        remaining.insert(contentsOf: moving, at: min(max(insertion, 0), remaining.count))
        self.order = remaining
    }
}

// MARK: Codable

extension TabBarLayout: Codable {
    private enum CodingKeys: String, CodingKey {
        case order
        case hidden
        /// Every tab the saving version knew.
        case knownTabs
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let orderIDs = try container.decodeIfPresent([String].self, forKey: .order) ?? []
        let hiddenIDs = try container.decodeIfPresent([String].self, forKey: .hidden) ?? []
        let knownIDs = try Set(container.decodeIfPresent([String].self, forKey: .knownTabs) ?? orderIDs)
        var hidden = Set(hiddenIDs.compactMap(Tab.tab(id:)))
        // A tab the saving version didn't have starts as it does by default.
        for tab in Tab.standardHidden where !knownIDs.contains(tab.id) {
            hidden.insert(tab)
        }
        self.init(order: orderIDs.compactMap(Tab.tab(id:)), hidden: hidden)
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.order.map(\.id), forKey: .order)
        try container.encode(self.order.filter { self.hidden.contains($0) }.map(\.id), forKey: .hidden)
        try container.encode(Tab.standardOrder.map(\.id), forKey: .knownTabs)
    }
}

// MARK: - NavigationItem + TabBarTab

extension NavigationItem: TabBarTab {
    static let standardOrder: [Self] = [
        .home, .explore, .charts, .likedMusic, .library, .history, .moodsAndGenres, .newReleases, .podcasts,
    ]
    static let standardHidden: Set<Self> = [.moodsAndGenres, .newReleases, .podcasts]
    static let fallback: Self = .home
}

// MARK: - YouTubeNavigationItem + TabBarTab

extension YouTubeNavigationItem: TabBarTab {
    static let standardOrder: [Self] = [
        .home, .subscriptions, .watchLater, .history, .playlists, .shorts, .explore, .likedVideos,
    ]
    static let standardHidden: Set<Self> = [.explore, .likedVideos]
    static let fallback: Self = .home
}

extension TabBarLayout where Tab == YouTubeNavigationItem {
    /// The tabs for someone who rearranged the YouTube sidebar: its items in
    /// their order, section after section, with the tabs that start hidden
    /// hidden. A sidebar left as it was gets the standard tabs instead.
    static func migrating(sidebarOrder: YouTubeSidebarOrder) -> Self {
        guard sidebarOrder.allItems != YouTubeSidebarOrder.standard.allItems else { return .standard }
        return Self(order: sidebarOrder.allItems, hidden: Tab.standardHidden)
    }
}
