import Foundation

// MARK: - PlayerBarArea

/// Where a customizable player bar item can sit.
enum PlayerBarArea: String, Codable, CaseIterable, Sendable {
    /// The media details side of the bar.
    case leading
    /// The row of buttons above the timeline.
    case center
    /// The options side of the bar.
    case trailing
    /// Inside the YouTube video settings (gear) menu instead of on the bar.
    case settingsMenu

    /// The areas of the player bar itself, the settings menu included.
    static let barAreas: [Self] = [.leading, .center, .trailing, .settingsMenu]
}

// MARK: - PlayerBarItemKind

/// The customizable items of one source's player bar.
protocol PlayerBarItemKind: RawRepresentable, CaseIterable, Hashable, Sendable where RawValue == String {
    /// Name shown in the customization sheet.
    var title: String { get }
    /// Symbol shown for the item in the customization sheet.
    var systemImage: String { get }
    /// Areas the item may be placed in.
    var allowedAreas: Set<PlayerBarArea> { get }
    /// Whether the item can appear more than once, like a space. Every other
    /// item appears at most once.
    var isRepeatable: Bool { get }
    /// A media details block (artwork, title, avatar, ...), wider than a button.
    var isDetailsBlock: Bool { get }
    /// A slider that sits on the bar, wider than a button but one row tall.
    var isSlider: Bool { get }
    /// The palette group the item is listed under.
    var category: PlayerBarItemCategory { get }
    /// The bar as it shipped, area by area.
    static var standardLayout: [PlayerBarArea: [Self]] { get }
}

// MARK: - PlayerBarItemCategory

/// How the customization sheet's palette groups items.
enum PlayerBarItemCategory: Int, CaseIterable, Comparable {
    case nowPlaying
    case playback
    case videoSettings
    case library
    case panels
    case spacing

    var title: String {
        switch self {
        case .nowPlaying: String(localized: "Now Playing")
        case .playback: String(localized: "Playback")
        case .videoSettings: String(localized: "Video Settings")
        case .library: String(localized: "Library and Sharing")
        case .panels: String(localized: "Panels and Windows")
        case .spacing: String(localized: "Spacing")
        }
    }

    /// Where the group's items can go, when that's not everywhere.
    var note: String? {
        switch self {
        case .nowPlaying: String(localized: "On the bar’s sides")
        default: nil
        }
    }

    static func < (lhs: Self, rhs: Self) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

// MARK: - PlayerBarConfiguration

/// Which items a player bar shows, and where.
///
/// Persisted as item raw values per area, so items added or removed in later
/// versions decode without failing: unknown ones are dropped, and new ones
/// stay off the bar until the user adds them. Items a layout saved in the
/// window toolbar, which is no longer customizable (ADR-0052), come back to
/// the bar where they stood in the standard layout.
struct PlayerBarConfiguration<Item: PlayerBarItemKind>: Equatable, Sendable {
    private(set) var leading: [Item] = []
    private(set) var center: [Item] = []
    private(set) var trailing: [Item] = []
    private(set) var settingsMenu: [Item] = []

    /// Builds a configuration, dropping repeats of items that can't repeat
    /// and items not allowed in the area they're listed in.
    init(leading: [Item], center: [Item], trailing: [Item], settingsMenu: [Item] = []) {
        let listed: [(PlayerBarArea, [Item])] = [
            (.leading, leading),
            (.center, center),
            (.trailing, trailing),
            (.settingsMenu, settingsMenu),
        ]
        for (area, items) in listed {
            for item in items where item.allowedAreas.contains(area) && (item.isRepeatable || !self.contains(item)) {
                self.modify(area) { $0.append(item) }
            }
        }
    }

    /// The bar as it shipped.
    static var standard: Self {
        let layout = Item.standardLayout
        return Self(
            leading: layout[.leading] ?? [],
            center: layout[.center] ?? [],
            trailing: layout[.trailing] ?? [],
            settingsMenu: layout[.settingsMenu] ?? []
        )
    }

    func items(in area: PlayerBarArea) -> [Item] {
        switch area {
        case .leading: self.leading
        case .center: self.center
        case .trailing: self.trailing
        case .settingsMenu: self.settingsMenu
        }
    }

    func contains(_ item: Item) -> Bool {
        self.area(of: item) != nil
    }

    /// Whether the player bar shows the item, its settings menu included.
    func isOnBar(_ item: Item) -> Bool {
        self.contains(item)
    }

    /// Where the item is, its first occurrence for a repeatable one.
    func area(of item: Item) -> PlayerBarArea? {
        PlayerBarArea.allCases.first { self.items(in: $0).contains(item) }
    }

    /// Items the palette offers: those not placed yet, and repeatable ones
    /// always. In declaration order.
    var paletteItems: [Item] {
        Item.allCases.filter { $0.isRepeatable || !self.contains($0) }
    }

    /// Adds `item` to `area` before the item at `index` (the end when nil or
    /// past it). A repeatable item is added again; any other item already
    /// placed moves from where it was. Returns false, changing nothing, when
    /// the item isn't allowed there.
    @discardableResult
    mutating func add(_ item: Item, to area: PlayerBarArea, at index: Int? = nil) -> Bool {
        if !item.isRepeatable,
           let current = self.area(of: item),
           let currentIndex = self.items(in: current).firstIndex(of: item)
        {
            return self.move(from: current, at: currentIndex, to: area, at: index)
        }
        guard item.allowedAreas.contains(area) else { return false }
        self.modify(area) { items in
            items.insert(item, at: min(max(index ?? Int.max, 0), items.count))
        }
        return true
    }

    /// Moves the item at `sourceIndex` in `source` to `area`, before the item
    /// at `index` there (the end when nil or past it). Returns false,
    /// changing nothing, when there is no such item or it isn't allowed there.
    @discardableResult
    mutating func move(from source: PlayerBarArea, at sourceIndex: Int, to area: PlayerBarArea, at index: Int? = nil) -> Bool {
        let sourceItems = self.items(in: source)
        guard sourceItems.indices.contains(sourceIndex) else { return false }
        let item = sourceItems[sourceIndex]
        guard item.allowedAreas.contains(area) else { return false }
        var target = index ?? Int.max
        self.modify(source) { $0.remove(at: sourceIndex) }
        // Taking it out from earlier in the same area shifts the target left.
        if source == area, sourceIndex < target {
            target -= 1
        }
        self.modify(area) { items in
            items.insert(item, at: min(max(target, 0), items.count))
        }
        return true
    }

    /// Takes the item at `index` in `area` off the bar.
    mutating func remove(from area: PlayerBarArea, at index: Int) {
        self.modify(area) { items in
            if items.indices.contains(index) {
                items.remove(at: index)
            }
        }
    }

    private mutating func modify(_ area: PlayerBarArea, _ change: (inout [Item]) -> Void) {
        switch area {
        case .leading: change(&self.leading)
        case .center: change(&self.center)
        case .trailing: change(&self.trailing)
        case .settingsMenu: change(&self.settingsMenu)
        }
    }
}

// MARK: - Items From the Old Toolbar

extension PlayerBarConfiguration {
    /// Puts items a layout kept in the window toolbar, which no longer takes
    /// them, back on the bar: each where it stands in the standard layout,
    /// after the standard items before it that are on the bar, and any other
    /// one at the end of the area that suits it. Spaces, and items already on
    /// the bar, are left out.
    mutating func restoreItemsFromToolbar(_ items: [Item]) {
        for item in items where !item.isRepeatable && !self.contains(item) {
            let area = Self.restoredArea(for: item)
            let current = self.items(in: area)
            var index = current.count
            if let standardItems = Item.standardLayout[area], let position = standardItems.firstIndex(of: item) {
                let before = standardItems[..<position]
                index = current.lastIndex(where: { before.contains($0) }).map { $0 + 1 } ?? 0
            }
            self.add(item, to: area, at: index)
        }
    }

    /// The item's area in the standard layout, or the one that suits what
    /// it does: details on the leading side, playback in the center, and
    /// everything else on the trailing side.
    static func restoredArea(for item: Item) -> PlayerBarArea {
        if let area = self.standard.area(of: item) {
            return area
        }
        let preferred: [PlayerBarArea] = switch item.category {
        case .nowPlaying: [.leading, .trailing]
        case .playback: [.center, .trailing]
        default: item.isDetailsBlock ? [.leading, .trailing] : [.trailing, .center, .leading]
        }
        return preferred.first { item.allowedAreas.contains($0) } ?? .trailing
    }

    /// Whether saved data still has the toolbar area, so loading it moves
    /// items back to the bar and the result should be saved.
    static func containsToolbar(_ data: Data) -> Bool {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return false }
        return object["toolbar"] != nil
    }
}

// MARK: Codable

extension PlayerBarConfiguration: Codable {
    private enum CodingKeys: String, CodingKey {
        case leading
        case center
        case trailing
        case settingsMenu
        /// The window toolbar's items, from before the toolbar was fixed.
        case toolbar
    }

    init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        func decode(_ key: CodingKeys) throws -> [Item] {
            let rawValues = try container.decodeIfPresent([String].self, forKey: key) ?? []
            return rawValues.compactMap(Item.init(rawValue:))
        }
        try self.init(
            leading: decode(.leading),
            center: decode(.center),
            trailing: decode(.trailing),
            settingsMenu: decode(.settingsMenu)
        )
        // The toolbar's own buttons are gone from the items, so only player
        // controls the user moved up are left to bring back.
        try self.restoreItemsFromToolbar(decode(.toolbar))
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(self.leading.map(\.rawValue), forKey: .leading)
        try container.encode(self.center.map(\.rawValue), forKey: .center)
        try container.encode(self.trailing.map(\.rawValue), forKey: .trailing)
        try container.encode(self.settingsMenu.map(\.rawValue), forKey: .settingsMenu)
    }
}
