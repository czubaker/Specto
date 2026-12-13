import CoreGraphics

/// Widths of the YouTube player bar's sides, from the items they show. The
/// standard layout comes out at the widths the bar had before it was
/// customizable: 294pt for full details (141pt compact) and 210pt of options.
enum YouTubePlayerBarMetrics {
    static let leadingInset: CGFloat = 14
    static let trailingInset: CGFloat = 12
    /// Room left after a side's title text, as the bar always had.
    static let titleTrailingGap: CGFloat = 16
    /// What the progress lane and the gaps around it need once both sides
    /// are compact; below it the details side hides.
    static let minimumCenterWidth: CGFloat = 229
    /// Room the progress lane keeps beside the row above it: what the
    /// minimum center width leaves around the standard row (skip back,
    /// play/pause, skip forward, volume).
    static let centerRowMargin: CGFloat = 99

    /// The capsule's height.
    static let barHeight: CGFloat = 52

    /// The fixed slot at the leading end that holds the video shrunk into the
    /// bar, or its thumbnail (ADR-0073): 16:9, inset from the capsule's top,
    /// bottom and end by `surfaceSlotInset`.
    static let surfaceSlotHeight: CGFloat = 40
    /// 40pt × 16 / 9, to the nearest point.
    static let surfaceSlotWidth: CGFloat = 71
    static let surfaceSlotInset: CGFloat = 6
    /// The slot's leading corners follow the capsule's end (concentric).
    static let surfaceSlotLeadingRadius: CGFloat = barHeight / 2 - surfaceSlotInset
    static let surfaceSlotTrailingRadius: CGFloat = 8

    static let thumbnailWidth: CGFloat = 57
    static let titleWidth: CGFloat = 129
    static let avatarSize: CGFloat = 24
    static let avatarTitleSpacing: CGFloat = 6
    /// `PlayerBarIconButton` and `PlayerBarIconMenu` are 28pt squares.
    static let buttonWidth: CGFloat = 28
    /// Fits "Subscribed" in the bar's 12pt semibold; longer translations
    /// shrink to fit.
    static let subscribeWidth: CGFloat = 92

    /// Whether the item is a media details block, which gets wider gaps.
    static func isBlock(_ item: YouTubePlayerBarItem) -> Bool {
        switch item {
        case .thumbnail, .channelAvatar, .videoInfo, .channelInfo, .subscribe: true
        default: false
        }
    }

    /// The item's width, or nil when it draws nothing at this size.
    static func width(of item: YouTubePlayerBarItem, compact: Bool) -> CGFloat? {
        switch item {
        case .thumbnail:
            self.thumbnailWidth
        case .channelAvatar:
            self.avatarSize
        case .subscribe:
            self.subscribeWidth
        case .videoInfo:
            compact ? nil : self.titleWidth
        case .channelInfo:
            compact ? self.avatarSize : self.avatarSize + self.avatarTitleSpacing + self.titleWidth
        case .space, .flexibleSpace:
            PlayerBarItemSpacing.space
        #if os(macOS)
            case .volumeSlider:
                PlayerBarVolumeSliderMetrics.inlineWidth
        #endif
        default:
            self.buttonWidth
        }
    }

    /// Whether the item hides from the leading side when the bar is too
    /// narrow for it: the video's details and rating, which the standard
    /// layout's leading side holds. Controls placed there stay.
    static func hidesWhenNarrow(_ item: YouTubePlayerBarItem) -> Bool {
        switch item {
        case .thumbnail, .channelAvatar, .videoInfo, .channelInfo, .subscribe, .subscribeIcon, .like, .dislike: true
        default: false
        }
    }

    /// Width of the items in a row and the gaps between them, without insets.
    private static func rowWidth(_ items: [YouTubePlayerBarItem], compact: Bool) -> CGFloat {
        PlayerBarItemSpacing.rowWidth(items.compactMap { item in
            self.width(of: item, compact: compact).map { (width: $0, isBlock: self.isBlock(item)) }
        })
    }

    /// Width of one side showing `items` (already filtered to the ones shown
    /// right now), with its inset from the capsule. Zero for an empty side.
    /// The leading side starts with the video slot when `hasSurfaceSlot`.
    static func sideWidth(
        _ items: [YouTubePlayerBarItem],
        area: PlayerBarArea,
        compact: Bool,
        hasSurfaceSlot: Bool = false
    ) -> CGFloat {
        let hasItems = items.contains { self.width(of: $0, compact: compact) != nil }
        let hasTitle = !compact && items.contains { $0 == .videoInfo || $0 == .channelInfo }
        let titleGap = hasTitle ? self.titleTrailingGap : 0
        if area == .leading, hasSurfaceSlot {
            let slot = self.surfaceSlotInset + self.surfaceSlotWidth
            guard hasItems else { return slot }
            return slot + PlayerBarItemSpacing.nextToBlock + self.rowWidth(items, compact: compact) + titleGap
        }
        guard hasItems else { return 0 }
        let inset = area == .leading ? self.leadingInset : self.trailingInset
        return inset + self.rowWidth(items, compact: compact) + titleGap
    }

    /// What the middle of the bar needs for the row above the timeline
    /// (already filtered to the items shown) and the lane around it.
    static func centerWidth(_ items: [YouTubePlayerBarItem]) -> CGFloat {
        max(self.minimumCenterWidth, self.rowWidth(items, compact: true) + self.centerRowMargin)
    }

    /// The bar width at or below which the leading side drops its details,
    /// so it can't collide with the transport controls.
    static func hiddenDetailsBreakpoint(
        leading: [YouTubePlayerBarItem],
        trailing: [YouTubePlayerBarItem],
        center: [YouTubePlayerBarItem],
        hasSurfaceSlot: Bool = false
    ) -> CGFloat {
        self.sideWidth(leading, area: .leading, compact: true, hasSurfaceSlot: hasSurfaceSlot)
            + self.sideWidth(trailing, area: .trailing, compact: true)
            + self.centerWidth(center)
    }

    /// The leading side below the breakpoint: its details gone, and nothing
    /// at all when only spaces would be left.
    static func narrowLeading(_ items: [YouTubePlayerBarItem]) -> [YouTubePlayerBarItem] {
        let kept = items.filter { !self.hidesWhenNarrow($0) }
        return kept.allSatisfy { $0 == .space || $0 == .flexibleSpace } ? [] : kept
    }
}
