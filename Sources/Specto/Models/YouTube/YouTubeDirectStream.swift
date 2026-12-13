import Foundation

// MARK: - YouTubeDirectStream

/// A stream of a video that the system's own player (`AVPlayer`) can open, with no web page
/// around it.
///
/// The Mac plays in a web view (ADR-0001). The Apple Watch has none, and on the iPhone and iPad
/// the system's player is what gives Picture in Picture and sound with the screen locked, so
/// there a video plays from this instead (ADR-0078).
struct YouTubeDirectStream: Equatable {
    let videoId: String
    var title: String?
    var channelName: String?
    /// Nil for a live stream.
    var duration: TimeInterval?
    var isLive = false

    /// The HLS master playlist: picture and sound, in every quality.
    let manifestURL: URL

    /// The sound-only playlists the manifest lists, the best first.
    var audioPlaylists: [HLSAudioRendition] = []

    /// The picture heights the manifest offers (1080, 720, ...), the tallest first.
    var videoHeights: [Int] = []

    /// Where the preview pictures for the time line are, in YouTube's own notation.
    var storyboardSpec: String?

    /// What a sound-only player should open: the best sound-only playlist in `language` (or the
    /// video's own language), or the whole manifest when it lists none.
    func audioURL(preferring language: String? = nil) -> URL {
        let best = self.audioPlaylists.filter(\.isHighQuality).isEmpty
            ? self.audioPlaylists
            : self.audioPlaylists.filter(\.isHighQuality)
        if let language, let match = best.first(where: { $0.matches(language: language) }) {
            return match.url
        }
        return (best.first(where: \.isDefault) ?? best.first)?.url ?? self.manifestURL
    }
}

// MARK: - HLSAudioRendition

/// One sound-only playlist of an HLS manifest (`#EXT-X-MEDIA:TYPE=AUDIO`).
struct HLSAudioRendition: Equatable {
    let url: URL
    let groupID: String
    let name: String?
    /// A language tag such as "en" or "de-DE"; nil when the video has one audio track.
    let language: String?
    let isDefault: Bool
    /// Whether this is the full-rate AAC track rather than the low-rate one YouTube also lists.
    let isHighQuality: Bool

    /// Whether the rendition is in `language`, comparing the language part only ("de" fits "de-DE").
    func matches(language: String) -> Bool {
        guard let own = self.language else { return false }
        func primary(_ tag: String) -> String {
            tag.split(whereSeparator: { $0 == "-" || $0 == "_" }).first.map { $0.lowercased() } ?? tag.lowercased()
        }
        return primary(own) == primary(language)
    }
}

// MARK: - YouTubeDirectStreamError

/// Why a video has no stream the system's player can open.
enum YouTubeDirectStreamError: Error, Equatable {
    /// YouTube won't play it for a signed-out viewer (age-restricted, private, members only,
    /// removed). `reason` is YouTube's own sentence, in the content language.
    case notPlayable(reason: String?)
    /// It plays on youtube.com, but the response lists no HLS manifest: a video just uploaded,
    /// or one with dubbed audio tracks. Its separate picture and sound files are listed, but
    /// YouTube serves only their first megabytes to a player without its attestation token.
    case noStream
}
