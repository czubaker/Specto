import SwiftUI

// MARK: - YouTubeToolbarDetails

/// The YouTube bar's details blocks in the window toolbar: the thumbnail,
/// the channel's avatar, the two lines of details, both together, and the
/// Subscribe button. Lines follow the same Item Options as on the bar.
struct YouTubeToolbarDetails: View {
    let item: YouTubePlayerBarItem

    @Environment(YouTubePlayerService.self) private var player
    @State private var settings = SettingsManager.shared

    /// The narrowest the details get when the toolbar is short of room.
    private static let detailsMinWidth: CGFloat = 120

    /// Whether the toolbar item can be narrowed yet, so the details can ask
    /// for their full width (see ``ToolbarItemFlexibleWidth``).
    @State private var canWiden = false

    var body: some View {
        switch self.item {
        case .thumbnail:
            Button(action: self.showVideo) {
                CachedAsyncImage(url: self.player.currentVideo?.thumbnailURL, targetSize: CGSize(width: 64, height: 36)) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                        .fill(.quaternary)
                }
                .frame(width: 50, height: 28)
                .clipShape(.rect(cornerRadius: 5, style: .continuous))
            }
            .buttonStyle(.plain)
            .help(self.player.currentVideo?.title ?? "")
            .accessibilityLabel(String(localized: "Thumbnail"))
        case .channelAvatar:
            self.avatar
        case .videoInfo:
            self.details(for: .videoInfo)
        case .channelInfo:
            HStack(spacing: YouTubePlayerBarMetrics.avatarTitleSpacing) {
                self.avatar
                self.details(for: .channelInfo)
            }
        case .subscribe:
            if let channelId = YouTubeToolbarItem.channelId(of: self.player) {
                YouTubePlayerBarSubscribeButton(channelId: channelId, client: self.player.youtubeClient, isCompact: false)
            }
        default:
            EmptyView()
        }
    }

    private var avatar: some View {
        YouTubePlayerBarChannelAvatar(
            url: self.player.currentChannel?.thumbnailURL,
            canOpenChannel: YouTubeToolbarItem.channelId(of: self.player) != nil,
            onOpenChannel: self.openChannel
        )
    }

    private func details(for item: YouTubePlayerBarItem) -> some View {
        let lines = self.settings.youtubePlayerBarDetails.lines(for: item) ?? .standard
        let first = self.line(lines.first)
        let second = lines.second.map { self.line($0) }
        let width = YouTubePlayerBarDetailsBlock.fittingWidth(first: first, second: second)
        let minWidth = min(Self.detailsMinWidth, width)
        let idealWidth = self.canWiden ? width : minWidth
        // Wide enough for the whole title when the toolbar has the room; the
        // title scrolls only when it doesn't.
        return YouTubePlayerBarDetailsBlock(
            first: first,
            second: second,
            width: width,
            minWidth: minWidth,
            idealWidth: idealWidth
        )
        .background {
            ToolbarItemFlexibleWidth(minWidth: minWidth, idealWidth: idealWidth, maxWidth: width) {
                if !self.canWiden {
                    self.canWiden = true
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    private func line(_ field: YouTubePlayerBarDetailField) -> YouTubePlayerBarDetailsBlock.Line {
        let player = self.player
        let identity = player.currentVideo?.videoId ?? "none"
        switch field {
        case .title:
            return .text(player.currentVideo?.title ?? String(localized: "Not Playing"), identity: "title-\(identity)")
        case .channel:
            let name = player.currentVideo?.channelName ?? player.currentChannel?.name ?? String(localized: "YouTube")
            return .link(name, isEnabled: YouTubeToolbarItem.channelId(of: player) != nil, action: self.openChannel)
        case .views:
            return .text(player.currentViewCountText ?? "", identity: "views")
        case .date:
            return .text(player.currentPublishedText ?? "", identity: "date")
        case .viewsAndDate:
            let text = [player.currentViewCountText, player.currentPublishedText].compactMap(\.self).joined(separator: " · ")
            return .text(text, identity: "viewsAndDate")
        case .subscribers:
            return .text(player.currentChannel?.subscriberCountText ?? "", identity: "subscribers", action: self.openChannel)
        }
    }

    private func openChannel() {
        guard let channelId = YouTubeToolbarItem.channelId(of: self.player) else { return }
        YouTubePageRefresh.shared.store?.navigationPath.append(.channel(channelId: channelId))
    }

    /// Back to the video: docks a popped-out video, or opens its watch page.
    private func showVideo() {
        guard let video = self.player.currentVideo else { return }
        if self.player.surfaceLocation == .floating {
            self.player.requestPopIn()
        } else if let store = YouTubePageRefresh.shared.store, store.navigationPath.last != .watch(video) {
            store.navigationPath.append(.watch(video))
        }
    }
}

// MARK: - MusicToolbarDetails

/// The YouTube Music bar's artwork and Title and Artist in the window
/// toolbar; either opens the full-screen player.
struct MusicToolbarDetails: View {
    let item: MusicPlayerBarItem

    @Environment(PlayerService.self) private var playerService

    var body: some View {
        if let track = self.playerService.currentTrack {
            Button(action: self.openFullScreenPlayer) {
                switch self.item {
                case .artwork:
                    SongThumbnailView(song: track, size: 28, cornerRadius: 5)
                default:
                    VStack(alignment: .leading, spacing: 2) {
                        Text(track.title)
                            .font(.system(size: 12, weight: .semibold))
                            .lineLimit(1)
                        Text(track.artistsDisplay)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: 220, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .help(String(localized: "Now Playing"))
        }
    }

    private func openFullScreenPlayer() {
        withAnimation(AppAnimation.standard) {
            self.playerService.showFullScreenPlayer = true
        }
    }
}
