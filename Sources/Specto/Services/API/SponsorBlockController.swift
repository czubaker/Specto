#if !os(watchOS)
    import Observation
    import SwiftUI

    // MARK: - SponsorBlockController

    /// Skips the parts of the current video that SponsorBlock's community marked (sponsor reads,
    /// "like and subscribe" reminders, and whatever else the viewer chose in Settings), and in a
    /// song the parts without music.
    ///
    /// It works on the player's reported position, so it skips in the iPhone and iPad app's own
    /// player and in YouTube's web player alike. `RootView` feeds it the position on the iPhone
    /// and iPad, `YouTubeSponsorBlockSkipper` on the Mac (ADR-0083).
    @MainActor
    @Observable
    final class SponsorBlockController {
        static let shared = SponsorBlockController()

        /// A part that was just jumped over; the player offers to go back into it.
        struct Skip: Equatable {
            let segment: SponsorBlockSegment
            let id = UUID()
        }

        /// The marked parts of the current video, in the kinds the viewer has switched on.
        private(set) var segments: [SponsorBlockSegment] = []
        private(set) var lastSkip: Skip?

        @ObservationIgnored private let client = SponsorBlockClient()
        @ObservationIgnored private var videoId: String?
        @ObservationIgnored private var loadTask: Task<Void, Never>?
        /// Parts the viewer went back into on purpose; they play.
        @ObservationIgnored private var allowed = Set<String>()
        @ObservationIgnored private let logger = DiagnosticsLogger.player

        /// The player moved to another video (or to none).
        func videoChanged(to videoId: String?) {
            guard videoId != self.videoId else { return }
            self.videoId = videoId
            self.reload()
        }

        /// Asks again for the current video: the viewer changed what is skipped.
        func reload() {
            self.loadTask?.cancel()
            self.segments = []
            self.lastSkip = nil
            self.allowed = []
            guard let videoId = self.videoId else { return }
            let categories = Self.skippedCategories(in: videoId)
            guard !categories.isEmpty else { return }
            self.loadTask = Task { [weak self, client] in
                do {
                    let segments = try await client.segments(videoId: videoId, categories: categories)
                    guard let self, !Task.isCancelled, self.videoId == videoId else { return }
                    self.segments = segments
                    self.logger.info("SponsorBlock: \(segments.count) marked parts")
                } catch {
                    // Without the marks the video simply plays whole.
                    self?.logger.info("SponsorBlock did not answer: \(error.localizedDescription)")
                }
            }
        }

        /// The kinds of parts skipped in this video.
        ///
        /// On the iPhone and iPad, YouTube and YouTube Music each have their own setting: in a video
        /// it is what the viewer chose for videos, in a song only what is not music. On the Mac it
        /// skips in YouTube videos only (Settings › YouTube): its songs play in YouTube Music's own
        /// player, which this doesn't follow.
        private static func skippedCategories(in videoId: String) -> Set<SponsorBlockSegment.Category> {
            let settings = SettingsManager.shared
            #if os(iOS)
                if MusicPlayback.isSong(videoId) {
                    return settings.musicSkipsNonMusicParts ? [.offTopicMusic] : []
                }
            #endif
            return settings.sponsorBlockEnabled ? settings.sponsorBlockCategories : []
        }

        /// Where to jump to, when `progress` is inside a part to skip.
        func skipTarget(videoId: String?, progress: Double, duration: Double) -> Double? {
            guard videoId == self.videoId, duration > 0 else { return nil }
            guard let segment = self.segments.first(where: { segment in
                progress >= segment.start && progress < segment.end - 0.3
                    && !self.allowed.contains(segment.id)
                    && segment.fits(videoDuration: duration)
            }) else { return nil }
            self.lastSkip = Skip(segment: segment)
            let target = min(segment.end, duration)
            self.logger.info("SponsorBlock: skipping from \(Int(progress)) s to \(Int(target)) s")
            return target
        }

        /// Goes back into the part that was just skipped; returns where it starts.
        func undoLastSkip() -> Double? {
            guard let skip = self.lastSkip else { return nil }
            self.allowed.insert(skip.segment.id)
            self.lastSkip = nil
            return skip.segment.start
        }

        func clearLastSkip(id: UUID) {
            if self.lastSkip?.id == id {
                self.lastSkip = nil
            }
        }
    }

    // MARK: - Names and colors

    extension SponsorBlockSegment.Category {
        var title: String {
            switch self {
            case .sponsor: String(localized: "Sponsor")
            case .selfPromotion: String(localized: "Self-Promotion")
            case .interaction: String(localized: "Like and Subscribe Reminder")
            case .intro: String(localized: "Intro")
            case .outro: String(localized: "Credits")
            case .preview: String(localized: "Preview or Recap")
            case .offTopicMusic: String(localized: "Non-Music Part of a Music Video")
            case .filler: String(localized: "Tangent or Joke")
            }
        }

        /// The colors SponsorBlock itself marks the kinds with.
        var color: Color {
            switch self {
            case .sponsor: Color(red: 0, green: 0.83, blue: 0)
            case .selfPromotion: Color(red: 1, green: 1, blue: 0)
            case .interaction: Color(red: 0.8, green: 0, blue: 1)
            case .intro: Color(red: 0, green: 1, blue: 1)
            case .outro: Color(red: 0.1, green: 0.2, blue: 0.93)
            case .preview: Color(red: 0, green: 0.56, blue: 0.84)
            case .offTopicMusic: Color(red: 1, green: 0.6, blue: 0)
            case .filler: Color(red: 0.45, green: 0, blue: 1)
            }
        }
    }
#endif
