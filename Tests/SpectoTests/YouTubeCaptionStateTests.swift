import Foundation
import Testing
@testable import Specto

// MARK: - YouTubeCaptionStateTests

/// The captions menu follows the caption track the watch page reports, so it
/// stays right when YouTube turns captions on by itself.
@Suite("YouTube caption state", .serialized, .tags(.service))
@MainActor
struct YouTubeCaptionStateTests {
    private let sut = YouTubePlayerService(
        playbackController: MockYouTubeWatchPlaybackController(),
        leaveVideoBehavior: { .popOutToWindow }
    )

    @Test("Captions YouTube turned on show as on")
    func reportedTrackTurnsSelectionOn() {
        #expect(self.sut.activeCaptionLanguageCode == nil)

        self.sut.syncCaptionState(reportedTrack: "a.en")

        #expect(self.sut.activeCaptionLanguageCode == "a.en")
    }

    @Test("An empty report shows captions as off")
    func emptyReportTurnsSelectionOff() {
        self.sut.syncCaptionState(reportedTrack: "a.en")

        self.sut.syncCaptionState(reportedTrack: "")

        #expect(self.sut.activeCaptionLanguageCode == nil)
    }

    @Test("A report the player can't make yet leaves the selection")
    func unknownReportLeavesSelection() {
        self.sut.syncCaptionState(reportedTrack: "a.en")

        self.sut.syncCaptionState(reportedTrack: nil)

        #expect(self.sut.activeCaptionLanguageCode == "a.en")
    }

    @Test("A menu pick isn't undone by a report sent before the player applied it")
    func menuPickHoldsAgainstStaleReports() {
        let picked = Date()
        self.sut.selectCaptionTrack(languageCode: ".fr")

        self.sut.syncCaptionState(reportedTrack: "", now: picked.addingTimeInterval(1))
        #expect(self.sut.activeCaptionLanguageCode == ".fr")

        self.sut.syncCaptionState(reportedTrack: ".fr", now: picked.addingTimeInterval(3))
        self.sut.syncCaptionState(reportedTrack: "", now: picked.addingTimeInterval(4))
        #expect(self.sut.activeCaptionLanguageCode == nil)
    }
}
