import SwiftUI

// MARK: - PlayerBarCustomization

/// Presents the customization sheet, from View → Customize Player Bar… (or
/// Tabs…, or Watch Page…), the account menu, and the player bar's context
/// menu. Shared, since player bars sit on pages that don't inherit the main
/// window's environment.
///
/// The sheet belongs to the main window, so presenting it brings that window
/// forward (opening it if it was closed), including when the request comes
/// from the detached video window's bar.
@MainActor
@Observable
final class PlayerBarCustomization {
    static let shared = PlayerBarCustomization()

    /// What the sheet edits. YouTube's sheet switches between its player bar
    /// and its watch page, so moving an item to the bar and hiding it on the
    /// page happen in one place; both sources' sheets have their tabs too.
    enum Page: Hashable {
        case playerBar
        case watchPage
        case tabs
    }

    var isPresented = false
    /// The source whose bar the sheet edits.
    private(set) var source: AppSource = .music
    var page: Page = .playerBar
    /// Shows the main window, which hosts the sheet. Set by the app.
    @ObservationIgnored var showMainWindow: (() -> Void)?

    func present(for source: AppSource, page: Page = .playerBar) {
        self.source = source
        // Only YouTube has a watch page.
        self.page = page == .watchPage && source != .video ? .playerBar : page
        self.isPresented = true
        self.showMainWindow?()
    }

    func presentWatchPage() {
        self.present(for: .video, page: .watchPage)
    }
}

// MARK: - PlayerBarCustomizationCommands

/// View → Customize Tabs…, Customize Player Bar…, and Customize Watch Page…,
/// next to the toolbar commands as in Finder. Each edits the source on
/// screen; the watch page is YouTube's.
struct PlayerBarCustomizationCommands: Commands {
    var body: some Commands {
        CommandGroup(after: .toolbar) {
            Button(String(localized: "Customize Tabs…")) {
                PlayerBarCustomization.shared.present(for: SettingsManager.shared.appSource, page: .tabs)
            }
            Button(String(localized: "Customize Player Bar…")) {
                PlayerBarCustomization.shared.present(for: SettingsManager.shared.appSource)
            }
            Button(String(localized: "Customize Watch Page…")) {
                PlayerBarCustomization.shared.presentWatchPage()
            }
            .disabled(!SettingsManager.shared.appMode.showsYouTube)
        }
    }
}

// MARK: - PlayerBarCustomizationSheet

/// Edits one source's player bar: drag items between the bar's sides, the
/// row above the timeline, YouTube's video settings menu, and the palette.
/// Its other pages order the toolbar's tabs and pick what YouTube's watch
/// page shows. Every change shows on the real bar, tabs, and page right away.
struct PlayerBarCustomizationSheet: View {
    let source: AppSource

    @Environment(\.dismiss) private var dismiss
    @Bindable private var settings = SettingsManager.shared
    @Bindable private var customization = PlayerBarCustomization.shared

    private var page: PlayerBarCustomization.Page {
        self.customization.page == .watchPage && self.source != .video ? .playerBar : self.customization.page
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    switch self.page {
                    case .playerBar:
                        Text(String(localized: "Customize Player Bar"))
                            .font(.title2.bold())
                        Text(String(localized: "Drag items into the player bar, or drag them out to remove them."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    case .watchPage:
                        Text("Customize Watch Page", comment: "Title of the watch page customization sheet")
                            .font(.title2.bold())
                        Text("Choose what shows around the video.", comment: "Watch page customization instructions")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    case .tabs:
                        Text(String(localized: "Customize Tabs"))
                            .font(.title2.bold())
                        Text(String(localized: "Choose the tabs the toolbar shows, and drag them into the order you like."))
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer()
                #if os(macOS)
                    Picker(String(localized: "Customize"), selection: self.$customization.page) {
                        Text(String(localized: "Player Bar")).tag(PlayerBarCustomization.Page.playerBar)
                        if self.source == .video {
                            Text("Watch Page", comment: "Customization sheet tab").tag(PlayerBarCustomization.Page.watchPage)
                        }
                        Text(String(localized: "Tabs")).tag(PlayerBarCustomization.Page.tabs)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                #else
                    // The iPad's video page doesn't follow the Watch Page's settings yet. Its
                    // Tabs page edits the tabs of the source on screen (`IPadPlayerBar`).
                    Picker(String(localized: "Customize"), selection: self.$customization.page) {
                        Text(String(localized: "Player Bar")).tag(PlayerBarCustomization.Page.playerBar)
                        Text(String(localized: "Tabs")).tag(PlayerBarCustomization.Page.tabs)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .fixedSize()
                #endif
            }

            switch (self.source, self.page) {
            #if os(macOS)
                case (.music, .tabs):
                    TabBarCustomizationEditor(layout: self.$settings.musicTabs)
                case (.video, .tabs):
                    TabBarCustomizationEditor(layout: self.$settings.youtubeTabs)
            #else
                case (.music, .tabs):
                    TabBarCustomizationEditor(layout: self.$settings.musicTabs)
                case (.video, .tabs):
                    TabBarCustomizationEditor(layout: self.$settings.youtubeTabs)
            #endif
            case (.music, _):
                PlayerBarCustomizationEditor(configuration: self.$settings.musicPlayerBar)
            case (.video, .playerBar):
                PlayerBarCustomizationEditor(configuration: self.$settings.youtubePlayerBar) {
                    YouTubePlayerBarItemOptions()
                }
            case (.video, .watchPage):
                YouTubeWatchPageCustomizationEditor()
            }

            HStack {
                Button(String(localized: "Restore Defaults")) {
                    withAnimation(AppAnimation.standard) {
                        switch (self.source, self.page) {
                        case (.music, .tabs):
                            self.settings.musicTabs = .standard
                        case (.video, .tabs):
                            self.settings.youtubeTabs = .standard
                        case (.music, _):
                            self.settings.musicPlayerBar = .standard
                        case (.video, .playerBar):
                            self.settings.youtubePlayerBar = .standard
                            self.settings.youtubePlayerBarDetails = .standard
                        case (.video, .watchPage):
                            self.settings.youtubeWatchPage = .standard
                        }
                    }
                }
                .compatGlassButton()
                Spacer()
                Button(String(localized: "Done")) {
                    self.dismiss()
                }
                .compatGlassProminentButton()
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        #if os(macOS)
            .frame(width: 980)
        #else
            .frame(maxWidth: 980)
        #endif
            // As in Finder, a bar item dropped anywhere off the bar comes off it.
            // The drop zones and the palette inside take their own drops first.
            .contentShape(.rect)
        #if os(macOS)
            .dropDestination(for: String.self) { payloads, _ in
                self.removeDroppedItem(payloads.first)
            }
        #else
            // iPadOS 26's drop takes an action with nothing to report back.
            .dropDestination(for: String.self) { payloads, _ in
                _ = self.removeDroppedItem(payloads.first)
            }
        #endif
    }

    /// Takes a bar item dropped outside every zone off the bar. A palette
    /// item dropped there does nothing.
    private func removeDroppedItem(_ encoded: String?) -> Bool {
        guard case let .placed(area, index) = encoded.flatMap(PlayerBarDragPayload.init) else { return false }
        withAnimation(AppAnimation.quick) {
            switch self.source {
            case .music: self.settings.musicPlayerBar.remove(from: area, at: index)
            case .video: self.settings.youtubePlayerBar.remove(from: area, at: index)
            }
        }
        return true
    }
}

// MARK: - PlayerBarDragPayload

/// What a drag carries: an item from the palette, or the item at a position
/// on the bar. Encoded as a string so it travels as plain text.
private enum PlayerBarDragPayload {
    case palette(rawValue: String)
    case placed(area: PlayerBarArea, index: Int)

    var encoded: String {
        switch self {
        case let .palette(rawValue): "palette|\(rawValue)"
        case let .placed(area, index): "placed|\(area.rawValue)|\(index)"
        }
    }

    init?(_ string: String) {
        let parts = string.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        switch parts.first {
        case "palette" where parts.count == 2:
            self = .palette(rawValue: parts[1])
        case "placed" where parts.count == 3:
            guard let area = PlayerBarArea(rawValue: parts[1]), let index = Int(parts[2]) else { return nil }
            self = .placed(area: area, index: index)
        default:
            return nil
        }
    }
}

private extension PlayerBarConfiguration {
    /// Drops a dragged item into `area` before the item at `index`.
    mutating func drop(_ encoded: String, in area: PlayerBarArea, at index: Int?) -> Bool {
        switch PlayerBarDragPayload(encoded) {
        case let .palette(rawValue):
            guard let item = Item(rawValue: rawValue) else { return false }
            return self.add(item, to: area, at: index)
        case let .placed(source, sourceIndex):
            return self.move(from: source, at: sourceIndex, to: area, at: index)
        case nil:
            return false
        }
    }
}

// MARK: - PlayerBarCustomizationEditor

/// The bar preview and the palette for one source, with the settings of the
/// items on the bar that have any between them.
private struct PlayerBarCustomizationEditor<Item: PlayerBarItemKind, Options: View>: View {
    @Binding var configuration: PlayerBarConfiguration<Item>
    @ViewBuilder var options: () -> Options

    private var hasSettingsMenu: Bool {
        Item.allCases.contains { $0.allowedAreas.contains(.settingsMenu) }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .center, spacing: 12) {
                PlayerBarDropZone(area: .leading, configuration: self.$configuration)
                VStack(spacing: 6) {
                    PlayerBarDropZone(area: .center, configuration: self.$configuration)
                    // Where the timeline runs, under the center row.
                    Capsule()
                        .fill(.tertiary)
                        .frame(height: 4)
                        .padding(.horizontal, 8)
                        .accessibilityHidden(true)
                }
                .frame(maxWidth: .infinity)
                PlayerBarDropZone(area: .trailing, configuration: self.$configuration)
            }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 32, style: .continuous))

            if self.hasSettingsMenu {
                HStack(spacing: 10) {
                    Label(String(localized: "Video Settings Menu"), systemImage: "gearshape")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    PlayerBarDropZone(area: .settingsMenu, configuration: self.$configuration)
                }
            }

            self.options()

            PlayerBarPalette(configuration: self.$configuration)
        }
        .animation(AppAnimation.quick, value: self.configuration)
    }
}

extension PlayerBarCustomizationEditor where Options == EmptyView {
    init(configuration: Binding<PlayerBarConfiguration<Item>>) {
        self.init(configuration: configuration) { EmptyView() }
    }
}

// MARK: - PlayerBarDropZone

/// One area of the bar preview. Dropping on an item inserts before it;
/// dropping on the free space after the items appends.
private struct PlayerBarDropZone<Item: PlayerBarItemKind>: View {
    let area: PlayerBarArea
    @Binding var configuration: PlayerBarConfiguration<Item>

    @Environment(\.layoutDirection) private var layoutDirection
    @State private var isTargeted = false
    @State private var targetedIndex: Int?
    /// The details block whose lines are being picked in a popover.
    @State private var editedDetailsIndex: Int?

    var body: some View {
        let items = self.configuration.items(in: self.area)
        HStack(spacing: 4) {
            // By position: spaces can repeat.
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                PlayerBarItemChip(item: item, showsTitle: false)
                #if os(iOS)
                    // Placed here, but the iPad's bar can't show it here.
                    .opacity(item.isLeftOutOnIPad(in: self.area) ? 0.35 : 1)
                #endif
                    .overlay(alignment: .leading) {
                        if self.targetedIndex == index {
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: 3)
                                .offset(x: -4.5)
                        }
                    }
                    .draggable(PlayerBarDragPayload.placed(area: self.area, index: index).encoded) {
                        PlayerBarItemChip(item: item, showsTitle: true)
                    }
                    .dropDestination(for: String.self) { payloads, _ in
                        payloads.first.map { self.configuration.drop($0, in: self.area, at: index) } ?? false
                    } isTargeted: { targeted in
                        if targeted {
                            self.targetedIndex = index
                        } else if self.targetedIndex == index {
                            self.targetedIndex = nil
                        }
                    }
                    .contextMenu {
                        PlayerBarItemMenu(item: item, placement: (self.area, index), configuration: self.$configuration)
                    }
                    .modifier(DetailLinesPopover(item: item, index: index, editedIndex: self.$editedDetailsIndex))
            }

            // Free space after the items; takes drops that append.
            self.freeSpace(insertingAt: nil, isFlexible: self.area == .center, isEmpty: items.isEmpty)
        }
        .padding(.horizontal, 9)
        .frame(minHeight: 46)
        .background {
            Capsule()
                .strokeBorder(
                    self.isTargeted ? Color.accentColor : Color.secondary.opacity(0.35),
                    style: StrokeStyle(lineWidth: self.isTargeted ? 2 : 1, dash: [4, 3])
                )
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(self.area.title(in: self.layoutDirection))
    }
}

private extension PlayerBarDropZone {
    /// Empty space in the zone that takes drops, inserting before the item
    /// at `index` (appending when nil).
    func freeSpace(insertingAt index: Int?, isFlexible: Bool, isEmpty: Bool) -> some View {
        Color.clear
            .frame(minWidth: isEmpty ? 120 : 12, maxWidth: isFlexible ? .infinity : nil)
            .frame(height: 40)
            .contentShape(.rect)
            .dropDestination(for: String.self) { payloads, _ in
                payloads.first.map { self.configuration.drop($0, in: self.area, at: index) } ?? false
            } isTargeted: { self.isTargeted = $0 }
            .accessibilityHidden(true)
    }
}

// MARK: - DetailLinesPopover

/// Clicking a YouTube details block on the bar preview picks its lines in a
/// popover; other chips do nothing on click.
private struct DetailLinesPopover<Item: PlayerBarItemKind>: ViewModifier {
    let item: Item
    let index: Int
    @Binding var editedIndex: Int?

    func body(content: Content) -> some View {
        if let item = self.item as? YouTubePlayerBarItem, item.hasDetailLines {
            content
                .onTapGesture {
                    self.editedIndex = self.index
                }
                .popover(isPresented: self.isPresented, arrowEdge: .bottom) {
                    YouTubeDetailLinesForm(item: item)
                }
        } else {
            content
        }
    }

    private var isPresented: Binding<Bool> {
        Binding(
            get: { self.editedIndex == self.index },
            set: {
                if !$0, self.editedIndex == self.index {
                    self.editedIndex = nil
                }
            }
        )
    }
}

// MARK: - PlayerBarPalette

/// Items to add: those not on the bar, and spaces always. Dropping a bar
/// item here takes it off the bar.
private struct PlayerBarPalette<Item: PlayerBarItemKind>: View {
    @Binding var configuration: PlayerBarConfiguration<Item>

    @State private var isTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Available Items", comment: "Header of the player bar customization palette")
                .font(.headline)

            // Grouped by what the items do, so the palette reads at a glance;
            // it scrolls rather than pushing the sheet off a small screen.
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(self.groups, id: \.category) { group in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text(group.category.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                if let note = group.category.note {
                                    Text(note)
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            LazyVGrid(columns: [GridItem(.adaptive(minimum: 92), spacing: 8)], alignment: .leading, spacing: 12) {
                                ForEach(group.items, id: \.self) { item in
                                    PlayerBarItemChip(item: item, showsTitle: true)
                                        .draggable(PlayerBarDragPayload.palette(rawValue: item.rawValue).encoded) {
                                            PlayerBarItemChip(item: item, showsTitle: true)
                                        }
                                        .contextMenu {
                                            PlayerBarItemMenu(item: item, placement: nil, configuration: self.$configuration)
                                        }
                                }
                            }
                        }
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 380)
            .frame(maxWidth: .infinity)
            .background {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(self.isTargeted ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06))
            }
            .dropDestination(for: String.self) { payloads, _ in
                guard case let .placed(area, index) = payloads.first.flatMap(PlayerBarDragPayload.init) else {
                    return false
                }
                self.configuration.remove(from: area, at: index)
                return true
            } isTargeted: { self.isTargeted = $0 }
        }
    }
}

private extension PlayerBarPalette {
    struct Group {
        let category: PlayerBarItemCategory
        let items: [Item]
    }

    /// The palette's items by category, in category order.
    var groups: [Group] {
        #if os(iOS)
            let items = self.configuration.paletteItems.filter { !$0.isLeftOutOnIPad }
        #else
            let items = self.configuration.paletteItems
        #endif
        return PlayerBarItemCategory.allCases.compactMap { category in
            let members = items.filter { $0.category == category }
            return members.isEmpty ? nil : Group(category: category, items: members)
        }
    }
}

// MARK: - PlayerBarItemMenu

/// Moves, adds, or removes an item without dragging.
private struct PlayerBarItemMenu<Item: PlayerBarItemKind>: View {
    let item: Item
    /// Where the item is on the bar; nil for a palette item.
    let placement: (area: PlayerBarArea, index: Int)?
    @Binding var configuration: PlayerBarConfiguration<Item>

    @Environment(\.layoutDirection) private var layoutDirection

    var body: some View {
        if let placement {
            let count = self.configuration.items(in: placement.area).count
            // Earlier in the row is to the right in right-to-left languages.
            let isRightToLeft = self.layoutDirection == .rightToLeft
            Button(isRightToLeft ? String(localized: "Move Right") : String(localized: "Move Left")) {
                self.configuration.move(from: placement.area, at: placement.index, to: placement.area, at: placement.index - 1)
            }
            .disabled(placement.index == 0)
            Button(isRightToLeft ? String(localized: "Move Left") : String(localized: "Move Right")) {
                self.configuration.move(from: placement.area, at: placement.index, to: placement.area, at: placement.index + 2)
            }
            .disabled(placement.index == count - 1)

            let destinations = PlayerBarArea.allCases.filter {
                $0 != placement.area && self.item.allowedAreas.contains($0)
            }
            if !destinations.isEmpty {
                Menu(String(localized: "Move To")) {
                    ForEach(destinations, id: \.self) { area in
                        Button(area.title(in: self.layoutDirection)) {
                            self.configuration.move(from: placement.area, at: placement.index, to: area)
                        }
                    }
                }
            }

            self.detailLinePickers

            Divider()
            Button(String(localized: "Remove from Player Bar"), role: .destructive) {
                self.configuration.remove(from: placement.area, at: placement.index)
            }
        } else {
            let destinations = PlayerBarArea.allCases.filter { self.item.allowedAreas.contains($0) }
            Menu(String(localized: "Add To")) {
                ForEach(destinations, id: \.self) { area in
                    Button(area.title(in: self.layoutDirection)) {
                        self.configuration.add(self.item, to: area)
                    }
                }
            }
            self.detailLinePickers
        }
    }
}

private extension PlayerBarItemMenu {
    /// First Line / Second Line for YouTube's details blocks.
    @ViewBuilder
    var detailLinePickers: some View {
        if let item = self.item as? YouTubePlayerBarItem, item.hasDetailLines {
            Divider()
            YouTubeDetailLinePickers(item: item)
        }
    }
}

// MARK: - PlayerBarItemChip

/// An item as the sheet shows it: its symbol in a tile, wider for media
/// details, with its name below in the palette.
private struct PlayerBarItemChip<Item: PlayerBarItemKind>: View {
    let item: Item
    /// Palette chips show the name below a larger tile; bar chips are
    /// compact, so a full bar fits the preview.
    let showsTitle: Bool

    var body: some View {
        VStack(spacing: 5) {
            self.tileContent
                .foregroundStyle(.primary)
                .frame(width: self.tileWidth, height: self.tileHeight)
                // Glass capsules, as the toolbar's own buttons are.
                .compatGlass(in: Capsule())
            if self.showsTitle {
                Text(self.item.title)
                    .font(.caption)
                    .multilineTextAlignment(.center)
                    .lineLimit(2, reservesSpace: true)
                    .frame(width: 88)
            }
        }
        .contentShape(.rect)
        .help(self.item.title)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(self.item.title)
    }

    /// The item's symbol; a slider adds a short track after it.
    @ViewBuilder
    private var tileContent: some View {
        let symbol = Image(systemName: self.item.systemImage)
            .font(.system(size: self.showsTitle ? 14 : 12, weight: .regular))
        if self.item.isSlider {
            HStack(spacing: 4) {
                symbol
                Capsule()
                    .fill(.tertiary)
                    .frame(width: self.showsTitle ? 26 : 22, height: 3)
                    .overlay(alignment: .leading) {
                        Capsule()
                            .frame(width: self.showsTitle ? 14 : 12, height: 3)
                    }
            }
        } else {
            symbol
        }
    }

    private var tileHeight: CGFloat {
        self.showsTitle ? 32 : 28
    }

    /// Media details blocks and sliders are wider on the real bar, so their
    /// tiles are too.
    private var tileWidth: CGFloat {
        let isWide = self.item.isDetailsBlock || self.item.isSlider
        switch (isWide, self.showsTitle) {
        case (true, true): return 64
        case (true, false): return 48
        case (false, true): return 32
        case (false, false): return 28
        }
    }
}

// MARK: - Area Titles

extension PlayerBarArea {
    /// The area's name as it appears on screen: the leading side is on the
    /// right in right-to-left languages.
    func title(in direction: LayoutDirection) -> String {
        let isRightToLeft = direction == .rightToLeft
        switch self {
        case .leading: return isRightToLeft ? String(localized: "Right Side") : String(localized: "Left Side")
        case .center: return String(localized: "Center")
        case .trailing: return isRightToLeft ? String(localized: "Left Side") : String(localized: "Right Side")
        case .settingsMenu: return String(localized: "Video Settings Menu")
        }
    }
}

#if os(iOS)

    // MARK: - Items the iPad Leaves Out

    extension PlayerBarItemKind {
        /// Whether the iPad's bar leaves the item out (`YouTubePlayerBar.leftOutOnIPad`): the
        /// palette doesn't offer it, and the preview dims it where it's placed.
        var isLeftOutOnIPad: Bool {
            (self as? YouTubePlayerBarItem).map { YouTubePlayerBar.leftOutOnIPad.contains($0) } ?? false
        }

        /// Whether the iPad's bar can't show the item in `area`: a left-out item anywhere, and
        /// AirPlay in the gear menu, which can't open the system's picker.
        func isLeftOutOnIPad(in area: PlayerBarArea) -> Bool {
            self.isLeftOutOnIPad || (area == .settingsMenu && (self as? YouTubePlayerBarItem) == .airPlay)
        }
    }

#endif
