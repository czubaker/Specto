import Foundation

// MARK: - YouTubeChannelUpload

/// One upload from a channel's public feed (ADR-0071): the video and the
/// exact time it went up, which orders uploads across channels and tells
/// which ones are new.
struct YouTubeChannelUpload: Hashable {
    let video: YouTubeVideo
    let publishedAt: Date
}
