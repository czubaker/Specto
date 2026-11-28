import SwiftUI

// MARK: - WindowToolbar

/// The main window's toolbar: the items the source's layout puts there, in
/// order, from its own buttons (Refresh, Notifications, Command Bar, …) to
/// player bar items moved up from the bar. As in Finder, Flexible Space takes
/// the room left over: items before the first one sit at the leading end,
/// items between two sit in the middle, and the rest at the trailing end.
/// Space leaves a gap between buttons.
struct WindowToolbar<ZoomControl: View>: ToolbarContent {
    let source: AppSource
    let youtubePlayer: YouTubePlayerService
    let youtubeStore: YouTubeViewModelStore
    /// For whether music is playing; nil in previews.
    var musicPlayer: PlayerService?
    let hasPersonalAccount: Bool
    let supportsCommandBar: Bool
    let presentCommandBar: () -> Void
    @ViewBuilder let zoomControl: () -> ZoomControl

    var body: some ToolbarContent {
        switch self.source {
        case .video:
            ForEach(Self.entries(self.youtubeItems)) { entry in
                self.toolbarEntry(entry) {
                    self.youtubeView(entry.item)
                }
            }
        case .music:
            ForEach(Self.entries(self.musicItems)) { entry in
                self.toolbarEntry(entry) {
                    self.musicView(entry.item)
                }
            }
        }
    }

    // MARK: Items

    private var youtubeItems: [YouTubePlayerBarItem] {
        SettingsManager.shared.youtubePlayerBar.items(in: .toolbar).filter { item in
            switch item {
            case .refresh, .zoom, .customizeWatchPage, .customize, .space, .flexibleSpace: true
            case .notifications: self.hasPersonalAccount
            case .thumbnail, .channelAvatar, .videoInfo, .channelInfo: self.youtubePlayer.currentVideo != nil
            case .subscribe:
                self.hasPersonalAccount && YouTubeToolbarItem.channelId(of: self.youtubePlayer) != nil
            default: YouTubeToolbarItem.isShown(item, player: self.youtubePlayer, hasPersonalAccount: self.hasPersonalAccount)
            }
        }
    }

    private var musicItems: [MusicPlayerBarItem] {
        SettingsManager.shared.musicPlayerBar.items(in: .toolbar).filter { item in
            switch item {
            case .customize, .space, .flexibleSpace: true
            case .commandBar: self.supportsCommandBar
            case .artwork, .songInfo: self.musicPlayer?.currentTrack != nil
            default: MusicToolbarItem.isShown(item, hasPersonalAccount: self.hasPersonalAccount)
            }
        }
    }

    @ViewBuilder
    private func youtubeView(_ item: YouTubePlayerBarItem) -> some View {
        switch item {
        case .refresh:
            // Reloads the page on screen like a browser's.
            Button {
                YouTubePageRefresh.shared.request()
            } label: {
                Label(String(localized: "Refresh"), systemImage: "arrow.clockwise")
            }
            .help(String(localized: "Refresh Page (⇧⌘R)"))
            .accessibilityIdentifier(AccessibilityID.MainWindow.refreshButton)
        case .notifications:
            YouTubeNotificationsButton(viewModel: self.youtubeStore.notifications) { video in
                self.youtubeStore.navigationPath.append(.watch(video))
            }
        case .zoom:
            self.zoomControl()
        case .customizeWatchPage:
            Button {
                PlayerBarCustomization.shared.presentWatchPage()
            } label: {
                Label(String(localized: "Customize Watch Page…"), systemImage: "rectangle.and.text.magnifyingglass")
            }
            .help(String(localized: "Customize Watch Page…"))
        case .customize:
            self.customizeButton
        case .thumbnail, .channelAvatar, .videoInfo, .channelInfo, .subscribe:
            YouTubeToolbarDetails(item: item)
        default:
            YouTubeToolbarItem(item: item)
        }
    }

    @ViewBuilder
    private func musicView(_ item: MusicPlayerBarItem) -> some View {
        switch item {
        case .commandBar:
            Button {
                self.presentCommandBar()
            } label: {
                Label(String(localized: "Command Bar"), systemImage: "sparkles")
            }
            .help(String(localized: "Open Command Bar (⌘K)"))
            .accessibilityIdentifier(AccessibilityID.MainWindow.aiButton)
        case .customize:
            self.customizeButton
        case .artwork, .songInfo:
            MusicToolbarDetails(item: item)
        default:
            MusicToolbarItem(item: item)
        }
    }

    private var customizeButton: some View {
        Button {
            PlayerBarCustomization.shared.present(for: self.source)
        } label: {
            Label(String(localized: "Customize Toolbar and Player Bar…"), systemImage: "slider.horizontal.3")
        }
        .help(String(localized: "Customize Toolbar and Player Bar…"))
    }

    // MARK: Layout

    private struct Entry<Item: PlayerBarItemKind>: Identifiable {
        let id: String
        let item: Item
        let placement: ToolbarItemPlacement
    }

    /// The items with their places: Flexible Space splits the toolbar into
    /// its leading end, its middle, and its trailing end, and isn't drawn
    /// itself. Without one, everything sits at the trailing end, as the
    /// toolbar always has.
    private static func entries<Item: PlayerBarItemKind>(_ items: [Item]) -> [Entry<Item>] {
        var segments: [[(offset: Int, item: Item)]] = [[]]
        for (offset, item) in items.enumerated() {
            if item.rawValue == "flexibleSpace" {
                segments.append([])
            } else {
                segments[segments.count - 1].append((offset, item))
            }
        }
        return segments.enumerated().flatMap { index, segment in
            let placement = Self.placement(ofSegment: index, count: segments.count)
            return segment.map { Entry(id: "\($0.offset)-\($0.item.rawValue)", item: $0.item, placement: placement) }
        }
    }

    static func placement(ofSegment index: Int, count: Int) -> ToolbarItemPlacement {
        switch self.region(ofSegment: index, count: count) {
        case .leading: .navigation
        case .middle: .principal
        // Not .primaryAction: on macOS that can land at the leading end,
        // beside the back button.
        case .trailing: .automatic
        }
    }

    enum Region: Equatable {
        case leading
        case middle
        case trailing
    }

    /// Which end of the toolbar the `index`th of `count` stretches between
    /// Flexible Spaces goes to.
    static func region(ofSegment index: Int, count: Int) -> Region {
        if index == count - 1 {
            return .trailing
        }
        return index == 0 ? .leading : .middle
    }

    @ToolbarContentBuilder
    private func toolbarEntry(_ entry: Entry<some PlayerBarItemKind>, @ViewBuilder content: () -> some View) -> some ToolbarContent {
        if entry.item.rawValue == "space" {
            // A clear gap, without a glass capsule of its own.
            self.backgroundless(placement: entry.placement) {
                Color.clear
                    .frame(width: 18, height: 10)
                    .accessibilityHidden(true)
            }
        } else if entry.item.isDetailsBlock || Self.isImage(entry.item) {
            // Text and pictures sit on the toolbar itself, not on glass.
            self.backgroundless(placement: entry.placement, content: content)
        } else {
            ToolbarItem(placement: entry.placement) {
                content()
            }
        }
    }

    private static func isImage(_ item: some PlayerBarItemKind) -> Bool {
        item.rawValue == "channelAvatar"
    }

    @ToolbarContentBuilder
    private func backgroundless(placement: ToolbarItemPlacement, @ViewBuilder content: () -> some View) -> some ToolbarContent {
        if #available(macOS 26.0, *) {
            ToolbarItem(placement: placement) {
                content()
            }
            .sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: placement) {
                content()
            }
        }
    }
}
