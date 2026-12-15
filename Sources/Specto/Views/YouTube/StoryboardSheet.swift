import CoreGraphics
import Foundation

// MARK: - StoryboardSheet

/// Parses a YouTube storyboard spec string into fetchable sprite-sheet URLs and
/// per-cell crop rects. Format confirmed against yt-dlp / NewPipe and a live
/// video: `base|level0|level1|…`, where `base` is a URL template with `$L`/`$N`
/// placeholders and each level is `width#height#frameCount#cols#rows#interval#N#sigh`.
///
/// Prefers Level 0 (typically a single `default.jpg` of ~100 cells), so one HTTP
/// fetch yields dozens of evenly-spaced timeline samples — ideal for ambient
/// color. All grid values are parsed from the live spec, never hardcoded.
struct StoryboardSheet {
    let sheetURLs: [URL]
    private let cols: Int
    private let rows: Int
    private let frameCount: Int

    /// Sanity caps on values parsed from the (untrusted) WebView spec, so a
    /// malformed or hostile spec can't overflow the arithmetic or trigger a
    /// flood of image fetches. A real Level-0 sheet is ~10×10 = 100 cells in a
    /// single image; these ceilings sit comfortably above that and fail closed.
    private static let maxGridDimension = 50
    private static let maxFrameCount = 10000
    static let maxSheets = 8
    /// The most sheets a preview resolves: hours of video at a high level.
    static let maxPreviewSheets = 64

    /// - Parameters:
    ///   - level: The storyboard level. Level 0 is the densest single sheet
    ///     (many tiny cells, right for ambient color); higher levels have
    ///     fewer, larger cells per sheet (right for the progress bar's frame
    ///     preview). Clamped to the levels the spec has.
    ///   - maxSheets: How many sheet URLs to resolve. The backdrop keeps the
    ///     default; the preview fetches one sheet at a time, so it can cover
    ///     long videos.
    init?(spec: String, level: Int = 0, maxSheets: Int = StoryboardSheet.maxSheets) {
        let parts = spec.components(separatedBy: "|")
        guard parts.count >= 2 else { return nil }
        let base = parts[0]

        let levelIndex = min(max(0, level), parts.count - 2)
        let fields = parts[levelIndex + 1].components(separatedBy: "#")
        guard fields.count >= 8,
              let cols = Int(fields[3]),
              let rows = Int(fields[4]),
              let frameCount = Int(fields[2]),
              cols > 0, cols <= Self.maxGridDimension,
              rows > 0, rows <= Self.maxGridDimension,
              frameCount > 0, frameCount <= Self.maxFrameCount
        else {
            return nil
        }
        let name = fields[6]
        let sigh = fields[7]

        let perSheet = cols * rows
        let sheetCount = min(
            Int((Double(frameCount) / Double(perSheet)).rounded(.up)),
            max(1, min(maxSheets, Self.maxPreviewSheets))
        )
        guard sheetCount > 0 else { return nil }

        var urls: [URL] = []
        for sheet in 0 ..< sheetCount {
            let resolved = base
                .replacingOccurrences(of: "$L", with: String(levelIndex))
                .replacingOccurrences(of: "$N", with: name)
                .appending("&sigh=\(sigh)")
                .replacingOccurrences(of: "$M", with: String(sheet))
            // The spec comes from the WebView; only fetch it natively when it
            // resolves to an https YouTube image host, so a hostile/mutated
            // spec can't point native requests at private/non-YouTube hosts.
            if let url = URL(string: resolved), Self.isAllowedStoryboardURL(url) {
                urls.append(url)
            }
        }
        guard !urls.isEmpty else { return nil }

        self.sheetURLs = urls
        self.cols = cols
        self.rows = rows
        self.frameCount = frameCount
    }

    /// Row-major crop rects (top-left origin, matching `CGImage.cropping`) for
    /// the real frames on the sheet at `sheetIndex`, derived from the actual
    /// fetched sheet pixel dimensions so we don't trust the spec's nominal cell
    /// size. The last sheet is capped to the remaining frames so padding cells
    /// (when `frameCount` isn't an exact multiple of the grid) aren't sampled —
    /// otherwise the tail color would stick across the padded cells.
    func cellRects(forSheetAt sheetIndex: Int, pixelWidth width: Int, height: Int) -> [CGRect] {
        let cellW = width / self.cols
        let cellH = height / self.rows
        guard cellW > 0, cellH > 0 else { return [] }
        let perSheet = self.cols * self.rows
        let remaining = self.frameCount - sheetIndex * perSheet
        guard remaining > 0 else { return [] }
        let cellsOnThisSheet = min(perSheet, remaining)
        var rects: [CGRect] = []
        for cell in 0 ..< cellsOnThisSheet {
            let row = cell / self.cols
            let col = cell % self.cols
            rects.append(CGRect(
                x: col * cellW,
                y: row * cellH,
                width: cellW,
                height: cellH
            ))
        }
        return rects
    }

    /// The sheet and cell showing the frame at `fraction` (0…1) of the video,
    /// held to the sheets this instance resolved.
    func frameLocation(forFraction fraction: Double) -> (sheet: Int, cell: Int) {
        let perSheet = self.cols * self.rows
        let lastAvailable = max(0, min(self.frameCount, self.sheetURLs.count * perSheet) - 1)
        let index = min(lastAvailable, Int(min(max(0, fraction), 1) * Double(self.frameCount)))
        return (index / perSheet, index % perSheet)
    }

    /// Whether a resolved storyboard URL is safe to fetch natively: `https`
    /// scheme on a YouTube image host. Guards the WebView→native trust boundary.
    private static func isAllowedStoryboardURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased()
        else {
            return false
        }
        return host == "ytimg.com" || host.hasSuffix(".ytimg.com")
    }
}
