import Testing
@testable import Specto

@Suite("YouTube timeline frame preview", .tags(.model))
struct YouTubePlayerBarTimelineLaneTests {
    @Test("The frame preview rises above a chapter label, leaving a gap")
    func previewClearsTheChapterLabel() {
        #expect(YouTubePlayerBarTimelineLane.chapterLabelLift(labelHeight: 0) == 0)
        // The preview's bottom rests 6pt above the track; a 44pt label's top
        // is 54pt above it, so the preview rises 54pt: 60pt above, a 6pt gap.
        #expect(YouTubePlayerBarTimelineLane.chapterLabelLift(labelHeight: 44) == 54)
    }
}
