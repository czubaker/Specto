import SwiftUI

// MARK: - VideoCard

/// Grid card for a YouTube video: 16:9 thumbnail with duration badge,
/// title, and channel/meta lines.
struct VideoCard: View {
    let video: YouTubeVideo
    /// The thumbnail's decode size; larger for zoomed-in Home cards.
    var thumbnailSize = CGSize(width: 320, height: 180)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            VideoThumbnailView(video: self.video, targetSize: self.thumbnailSize)

            VStack(alignment: .leading, spacing: 3) {
                // Both title lines are always reserved, so every card in a
                // grid row or shelf is the same height: a one-line title sits
                // where a two-line one starts, and a lazy shelf, which sizes
                // its height from the cards it has built, never squeezes a
                // card's thumbnail or title.
                Text(self.video.title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(2, reservesSpace: true)
                    .multilineTextAlignment(.leading)

                if let channelName = self.video.channelName {
                    Text(channelName)
                        .font(.system(size: 11))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let metaText = self.metaText {
                    Text(metaText)
                        .font(.system(size: 11))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityLabel(self.accessibilityText)
    }

    private var metaText: String? {
        let parts = [self.video.viewCountText, self.video.publishedText].compactMap(\.self)
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    private var accessibilityText: String {
        var parts = [self.video.title]
        if self.video.isMembersOnly {
            parts.append(String(localized: "Members only", comment: "Badge on videos only the channel's members can watch"))
        }
        if let channelName = self.video.channelName {
            parts.append(channelName)
        }
        if let metaText = self.metaText {
            parts.append(metaText)
        }
        if let percent = self.video.watchedPercent {
            parts.append(String(
                localized: "Watched \(percent)%",
                comment: "Accessibility label for a partially-watched video card"
            ))
        }
        return parts.joined(separator: ", ")
    }
}

// MARK: - VideoThumbnailView

/// 16:9 video thumbnail with a duration (or LIVE) badge.
struct VideoThumbnailView: View {
    let video: YouTubeVideo
    var targetSize = CGSize(width: 320, height: 180)

    var body: some View {
        // The 16:9 frame comes first and the image fills it from an overlay,
        // so a thumbnail of another shape (4:3, vertical) is cropped to the
        // frame instead of resizing the card.
        Color.clear
            .aspectRatio(16 / 9, contentMode: .fit)
            .overlay {
                CachedAsyncImage(
                    url: self.video.thumbnailURL,
                    targetSize: self.targetSize
                ) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    Rectangle()
                        .fill(.quaternary)
                        .overlay {
                            Image(systemName: "play.rectangle")
                                .font(.system(size: 24))
                                .foregroundStyle(.tertiary)
                        }
                }
            }
            .overlay(alignment: .bottom) {
                if let percent = self.video.watchedPercent {
                    self.watchedProgressBar(percent: percent)
                }
            }
            .clipShape(.rounded(CornerRadius.medium))
            .overlay(alignment: .bottomTrailing) {
                self.badge
            }
            .overlay(alignment: .topLeading) {
                if self.video.isMembersOnly {
                    self.membersOnlyBadge
                }
            }
    }

    /// Green, as YouTube marks videos only the channel's members can watch.
    private var membersOnlyBadge: some View {
        HStack(spacing: 3) {
            Image(systemName: "star.fill")
                .font(.system(size: 8))
            Text("Members only", comment: "Badge on videos only the channel's members can watch")
                .font(.system(size: 10, weight: .semibold))
        }
        .thumbnailBadge(Color(red: 0.18, green: 0.55, blue: 0.34))
        .accessibilityElement(children: .combine)
    }

    /// Thin red resume-progress bar pinned flush to the thumbnail's bottom edge.
    /// Clipped by the parent's rounded corners. Exposed as its own labeled
    /// accessibility element so consumers that combine children (the related
    /// rail and list rows) announce the watched percent; `VideoCard` overrides
    /// this with its own curated label, which already includes it.
    @ViewBuilder
    private func watchedProgressBar(percent: Int) -> some View {
        let fraction = CGFloat(min(max(percent, 0), 100)) / 100
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(.white.opacity(0.3))
            Rectangle()
                .fill(.red)
                .scaleEffect(x: fraction, anchor: .leading)
        }
        .frame(height: 3)
        .accessibilityElement()
        .accessibilityLabel(Text(
            "Watched \(percent)%",
            comment: "Accessibility label describing how much of a video has been watched"
        ))
    }

    @ViewBuilder
    private var badge: some View {
        if self.video.isLive {
            Text("LIVE", comment: "Badge on live stream thumbnails")
                .font(.system(size: 10, weight: .bold))
                .thumbnailBadge(.red.opacity(0.9))
        } else if let lengthText = self.video.lengthText {
            Text(lengthText)
                .font(.system(size: 10, weight: .semibold).monospacedDigit())
                .thumbnailBadge(.black.opacity(0.75))
        }
    }
}

// MARK: - Thumbnail Badge

extension View {
    /// A white text badge (duration, LIVE, members only, video count) in a
    /// corner of a ``CornerRadius/medium`` thumbnail, inset 6 pt and rounded
    /// concentric with the thumbnail's corner. Video, playlist and podcast
    /// episode cards share it.
    func thumbnailBadge(_ fill: some ShapeStyle) -> some View {
        let inset: CGFloat = 6
        return self
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(fill, in: .rounded(CornerRadius.concentric(CornerRadius.medium, inset: inset)))
            .foregroundStyle(.white)
            .padding(inset)
    }
}

#Preview {
    VideoCard(
        video: YouTubeVideo(
            videoId: "preview",
            title: "A Very Interesting Video About Swift Concurrency and Other Things",
            channelName: "Apple Developer",
            lengthText: "28:01",
            viewCountText: "29K views",
            publishedText: "1 year ago",
            watchedPercent: 65
        )
    )
    .frame(width: 320)
    .padding()
}
