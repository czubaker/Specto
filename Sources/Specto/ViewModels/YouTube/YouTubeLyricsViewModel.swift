import Foundation
import Observation

// MARK: - YouTubeLyricsViewModel

/// One video's lyrics from LRCLib, looked up from its title and channel, or
/// from what the user types when that finds the wrong song or none.
@MainActor
@Observable
final class YouTubeLyricsViewModel {
    enum State: Equatable {
        case idle
        case searching
        case found(YouTubeLyricsLookup.Match)
        case notFound
        case failed
        /// The search field, after the user asked to search again.
        case editing
    }

    private(set) var state: State = .idle
    /// How much later than LRCLib's timestamps the lines come in this video,
    /// for intros and the like; remembered per video.
    private(set) var offset: TimeInterval = 0
    /// What the lookup searches for; editable.
    var query: YouTubeLyricsQuery
    /// Whether the watch page shows the lyrics panel: once lyrics were
    /// found, or once the user chose to search by hand. Find Lyrics lives
    /// in the account menu, so the panel stays off the page until then.
    private(set) var showsPanel = false
    /// Whether this video can show lyrics (not live, no live chat, lyrics
    /// on in the watch page's layout); set by the watch page.
    var isAvailable = false
    /// The video's length for the length check; set by the watch page.
    var durationProvider: (@MainActor () -> TimeInterval?)?
    /// A short note for the page after a lookup the user asked for found
    /// nothing or failed, while the panel is off the page.
    private(set) var notice: String?
    private var isUserLookup = false

    let videoId: String
    private let lookup: YouTubeLyricsLookup
    private var task: Task<Void, Never>?
    private var generation = 0
    private let logger = DiagnosticsLogger.player

    private let offsets: YouTubeLyricsOffsets

    init(
        videoId: String,
        title: String,
        channelName: String?,
        lookup: YouTubeLyricsLookup = YouTubeLyricsLookup(),
        offsets: YouTubeLyricsOffsets = YouTubeLyricsOffsets()
    ) {
        self.videoId = videoId
        self.query = YouTubeLyricsQuery(videoTitle: title, channelName: channelName)
        self.lookup = lookup
        self.offsets = offsets
        self.offset = offsets.offset(for: videoId)
    }

    /// The step of the panel's Earlier and Later buttons.
    static let offsetStep: TimeInterval = 0.5

    /// An offset as the panel shows it: "+1.5 s", "−0.5 s", "0 s".
    static func offsetText(_ offset: TimeInterval) -> String {
        let value = abs(offset).formatted(.number.precision(.fractionLength(0 ... 1)))
        let sign = offset > 0 ? "+" : offset < 0 ? "−" : ""
        return String(localized: "\(sign)\(value) s")
    }

    /// Moves the lines later (positive) or earlier, within a minute.
    func adjustOffset(by delta: TimeInterval) {
        self.setOffset(self.offset + delta)
    }

    func resetOffset() {
        self.setOffset(0)
    }

    private func setOffset(_ value: TimeInterval) {
        let stepped = (min(max(value, -60), 60) / Self.offsetStep).rounded() * Self.offsetStep
        self.offset = stepped
        self.offsets.setOffset(stepped, for: self.videoId)
    }

    /// Takes the full title and channel once the watch page has them, while
    /// nothing has been looked up yet.
    func updateQuery(title: String, channelName: String?) {
        guard self.state == .idle else { return }
        self.query = YouTubeLyricsQuery(videoTitle: title, channelName: channelName)
    }

    /// Looks the lyrics up, replacing a lookup in progress.
    func find(duration: TimeInterval?) {
        self.startLookup(duration: duration, isUserLookup: false)
    }

    /// Find Lyrics in the account menu: looks them up and, when that finds
    /// nothing, leaves a note rather than an empty panel.
    func findLyrics() {
        self.notice = nil
        self.startLookup(duration: self.durationProvider?(), isUserLookup: true)
    }

    private func startLookup(duration: TimeInterval?, isUserLookup: Bool) {
        self.task?.cancel()
        self.task = Task { await self.lookUp(duration: duration, isUserLookup: isUserLookup) }
    }

    /// One lookup, asked for by the user or not; internal so tests can await it.
    func lookUp(duration: TimeInterval?, isUserLookup: Bool) async {
        self.isUserLookup = isUserLookup
        await self.run(duration: duration)
    }

    func clearNotice() {
        self.notice = nil
    }

    /// Looks up what the user typed, as free text, taking the closest song
    /// whatever its length (a live take, a remix).
    func search(_ text: String, duration: TimeInterval?) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        self.query = YouTubeLyricsQuery(artist: nil, title: trimmed)
        self.isUserLookup = false
        self.task?.cancel()
        self.task = Task { await self.run(duration: duration, enforcingLength: false) }
    }

    /// Back to the search field, as when the wrong song was found.
    func showSearch() {
        self.task?.cancel()
        self.generation += 1
        self.notice = nil
        self.showsPanel = true
        self.state = .editing
    }

    func cancel() {
        self.task?.cancel()
        self.task = nil
        if self.state == .searching {
            self.state = .idle
        }
    }

    /// Runs one lookup; internal so tests can await it.
    func run(duration: TimeInterval?, enforcingLength: Bool = true) async {
        self.generation += 1
        let generation = self.generation
        self.state = .searching
        do {
            let match = try await self.lookup.find(self.query, duration: duration, enforcingLength: enforcingLength)
            guard generation == self.generation, !Task.isCancelled else { return }
            self.state = match.map(State.found) ?? .notFound
        } catch {
            guard generation == self.generation, !Task.isCancelled else { return }
            self.logger.error("YouTube lyrics lookup failed: \(error.localizedDescription)")
            self.state = .failed
        }
        switch self.state {
        case .found:
            self.showsPanel = true
        case .notFound where self.isUserLookup && !self.showsPanel:
            self.notice = String(localized: "No lyrics found for “\(self.query.text)”.")
        case .failed where self.isUserLookup && !self.showsPanel:
            self.notice = String(localized: "Couldn’t reach LRCLib.")
        default:
            break
        }
    }
}

// MARK: - YouTubeLyricsOffsets

/// Each video's lyrics timing offset, newest first, the last few hundred.
struct YouTubeLyricsOffsets {
    private struct Entry: Codable {
        let videoId: String
        let offset: TimeInterval
    }

    static let key = "youtube.lyrics.offsets"
    static let limit = 300

    var defaults: UserDefaults = .standard

    func offset(for videoId: String) -> TimeInterval {
        self.entries.first { $0.videoId == videoId }?.offset ?? 0
    }

    func setOffset(_ offset: TimeInterval, for videoId: String) {
        var entries = self.entries.filter { $0.videoId != videoId }
        if offset != 0 {
            entries.insert(Entry(videoId: videoId, offset: offset), at: 0)
        }
        let data = try? JSONEncoder().encode(Array(entries.prefix(Self.limit)))
        self.defaults.set(data, forKey: Self.key)
    }

    private var entries: [Entry] {
        guard let data = self.defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([Entry].self, from: data)) ?? []
    }
}
