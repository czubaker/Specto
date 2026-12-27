import Foundation

// MARK: - DownloadOption

/// A quality a video can be downloaded in, and about how large the file will be.
package struct DownloadOption: Equatable, Identifiable, Sendable {
    /// The quality as YouTube names it: 720 for "720p60". A tall or a very wide video's picture
    /// has another height than that.
    package let height: Int
    /// The picture and the sound together; nil where YouTube didn't say.
    package let byteCount: Int64?

    package var id: Int {
        self.height
    }

    package init(height: Int, byteCount: Int64?) {
        self.height = height
        self.byteCount = byteCount
    }

    /// The quality YouTube names a picture of this size by. 1080p is what fits a 1920 by 1080
    /// frame, or that frame stood on its side: a short of 1080 by 1920 and a film of 1920 by 804 both are.
    package static func quality(width: Int, height: Int) -> Int {
        let (short, long) = (min(width, height), max(width, height))
        return max(short, Int((Double(long) * 9 / 16).rounded()))
    }

    /// What a download asks for when nobody chose.
    package static let standardHeight = 720

    /// Every quality YouTube has in H.264, which a download is made of (`VideoCaptureScript`),
    /// for a video whose own list can't be had. YouTube gives the nearest it has.
    package static let withoutSizes = [1080, 720, 480, 360, 240, 144].map { DownloadOption(height: $0, byteCount: nil) }

    /// The qualities a `player` answer lists for its video, the best first.
    ///
    /// YouTube states the length of every picture and sound file. A download is made of one of
    /// each, the ones the page's player picks when it is told that only H.264 and AAC can be
    /// decoded, and came out within half a percent of their sum (2026-12-25, five videos).
    package static func options(inPlayer player: [String: Any]) -> [DownloadOption] {
        let streamingData = player["streamingData"] as? [String: Any]
        let formats = streamingData?["adaptiveFormats"] as? [[String: Any]] ?? []
        // The player takes the better sound at every quality of the picture. A dubbed video has
        // a file of nearly the same length for each language.
        let sound = formats.filter { Self.codec(of: $0, is: "mp4a") }.compactMap(Self.byteCount).max()

        // The length of each quality's picture; 0 where it isn't given.
        var pictures: [Int: Int64] = [:]
        for format in formats where Self.codec(of: format, is: "avc1") {
            guard let height = Self.height(of: format), height <= 1080 else { continue }
            // Two files of one quality: the larger, so that the size isn't promised too small.
            pictures[height] = max(pictures[height] ?? 0, Self.byteCount(format) ?? 0)
        }
        return pictures.sorted { $0.key > $1.key }.map { height, picture in
            guard picture > 0, let sound else {
                return DownloadOption(height: height, byteCount: nil)
            }
            return DownloadOption(height: height, byteCount: picture + sound)
        }
    }

    private static func codec(of format: [String: Any], is codec: String) -> Bool {
        (format["mimeType"] as? String)?.contains(codec) == true
    }

    private static func height(of format: [String: Any]) -> Int? {
        let label = (format["qualityLabel"] as? String)?.prefix { $0.isNumber }
        return label.flatMap { Int($0) } ?? format["height"] as? Int
    }

    private static func byteCount(_ format: [String: Any]) -> Int64? {
        guard let length = (format["contentLength"] as? String).flatMap(Int64.init), length > 0 else { return nil }
        return length
    }
}
