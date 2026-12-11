import Testing
@testable import Specto

/// Unit tests for HapticService.
@Suite(.tags(.service))
struct HapticServiceTests {
    /// Only gestures without a click of their own get feedback (ADR-0076):
    /// clicks already tick the trackpad.
    @Test("Feedback exists only for gestures, not clicks")
    func onlyGestureFeedback() {
        #expect(HapticService.FeedbackType.allCases == [.sliderBoundary, .swipeThreshold])
    }
}
