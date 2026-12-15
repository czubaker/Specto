import Foundation

// MARK: - SponsorBlockSegment

/// A part of a video that SponsorBlock's community marked as skippable (sponsor.ajay.app).
struct SponsorBlockSegment: Identifiable, Hashable {
    /// SponsorBlock's kinds of skippable parts, by its own names.
    enum Category: String, CaseIterable {
        case sponsor
        case selfPromotion = "selfpromo"
        case interaction
        case intro
        case outro
        case preview
        case offTopicMusic = "music_offtopic"
        case filler

        /// What is skipped until the viewer chooses: sponsor reads, self-promotion, and
        /// "like and subscribe" reminders.
        static let skippedByDefault: Set<Category> = [.sponsor, .selfPromotion, .interaction]
    }

    /// SponsorBlock's own identifier of the submission.
    let id: String
    let category: Category
    /// Seconds from the start of the video.
    let start: Double
    let end: Double
    /// How long the video was when the part was marked; 0 when SponsorBlock doesn't know. A
    /// video that has since been cut no longer matches its marks.
    var videoDuration: Double = 0

    /// Whether the marks still fit a video of `duration` seconds.
    func fits(videoDuration duration: Double) -> Bool {
        guard self.videoDuration > 0, duration > 0 else { return true }
        return abs(self.videoDuration - duration) <= 2
    }
}
