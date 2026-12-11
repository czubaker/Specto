import SwiftUI

// MARK: - YouTubeWatchChannelRow

/// The watch page's channel row: the channel at the leading end, and Subscribe
/// pinned to the trailing end, where its edge meets the description's below
/// (in a right-to-left layout, both mirror to the left). In a narrow window
/// the channel gives way: its name truncates, and Subscribe keeps its size.
struct YouTubeWatchChannelRow<Channel: View, Actions: View>: View {
    @ViewBuilder let channel: () -> Channel
    @ViewBuilder let actions: () -> Actions

    var body: some View {
        HStack(spacing: 12) {
            self.channel()
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                self.actions()
            }
            .fixedSize()
        }
        .frame(maxWidth: .infinity)
    }
}

// MARK: - YouTubeWatchChannelInfo

/// The channel's avatar and name, over its subscriber count, opening the
/// channel. One line each: a long name truncates.
struct YouTubeWatchChannelInfo: View {
    let channel: YouTubeChannel
    let showsSubscribers: Bool

    var body: some View {
        NavigationLink(value: YouTubeRoute.channel(channelId: self.channel.channelId)) {
            HStack(spacing: 10) {
                CachedAsyncImage(
                    url: self.channel.thumbnailURL,
                    targetSize: CGSize(width: 36, height: 36)
                ) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Circle().fill(.quaternary)
                }
                .frame(width: 36, height: 36)
                .clipShape(.circle)

                VStack(alignment: .leading, spacing: 2) {
                    Text(self.channel.name)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if self.showsSubscribers, let subscriberCountText = self.channel.subscriberCountText {
                        Text(subscriberCountText)
                            .font(.system(size: 11))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
