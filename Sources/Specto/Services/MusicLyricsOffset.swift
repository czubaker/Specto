import Foundation
import Observation

// MARK: - MusicLyricsOffset

/// How much later than its lyrics say the playing song's lines come, saved per
/// song. One shared value, so every lyrics view on screen (the sidebar and the
/// full screen player) displays, seeks and polls with the same timing.
@MainActor
@Observable
final class MusicLyricsOffset {
    static let shared = MusicLyricsOffset()

    /// Within a minute either way, in steps of `YouTubeLyricsViewModel.offsetStep`.
    static let limit: TimeInterval = 60

    private(set) var videoId: String?
    private(set) var seconds: TimeInterval = 0

    @ObservationIgnored private let offsets: YouTubeLyricsOffsets

    init(offsets: YouTubeLyricsOffsets = YouTubeLyricsOffsets()) {
        self.offsets = offsets
    }

    var milliseconds: Int {
        Int((self.seconds * 1000).rounded())
    }

    /// Takes the saved offset of the song now playing.
    func load(for videoId: String?) {
        guard videoId != self.videoId else { return }
        self.videoId = videoId
        self.seconds = videoId.map { self.offsets.offset(for: $0) } ?? 0
    }

    /// Sets and saves the playing song's offset, stepped and within the limit.
    func set(_ seconds: TimeInterval) {
        let step = YouTubeLyricsViewModel.offsetStep
        let stepped = (min(max(seconds, -Self.limit), Self.limit) / step).rounded() * step
        self.seconds = stepped
        if let videoId = self.videoId {
            self.offsets.setOffset(stepped, for: videoId)
        }
    }
}
