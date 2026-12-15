import Testing
@testable import Specto

@Suite("Video volume commands", .tags(.model))
struct VideoVolumeCommandTests {
    @Test("Volume Up and Down move by a tenth and stop at the ends")
    func levelMovesByTenths() {
        #expect(VideoVolumeCommand.level(0.5, changedBy: 0.1) == 0.6)
        #expect(VideoVolumeCommand.level(0.5, changedBy: -0.1) == 0.4)
        #expect(VideoVolumeCommand.level(0.55, changedBy: 0.1) == 0.65)
        #expect(VideoVolumeCommand.level(0.95, changedBy: 0.1) == 1)
        #expect(VideoVolumeCommand.level(1, changedBy: 0.1) == 1)
        #expect(VideoVolumeCommand.level(0.05, changedBy: -0.1) == 0)
        #expect(VideoVolumeCommand.level(0, changedBy: -0.1) == 0)
    }

    @Test("Ten presses cross the whole range")
    func tenPressesCrossTheRange() {
        var level = 1.0
        for _ in 0 ..< 10 {
            level = VideoVolumeCommand.level(level, changedBy: -0.1)
        }
        #expect(level == 0)
    }

    @Test("Unmute comes back to the level Mute silenced")
    func unmuteRestoresTheLevel() {
        #expect(VideoVolumeCommand.levelAfterUnmute(before: 0.3) == 0.3)
        // Silent from the slider, not from Mute: full.
        #expect(VideoVolumeCommand.levelAfterUnmute(before: nil) == 1)
        #expect(VideoVolumeCommand.levelAfterUnmute(before: 0) == 1)
    }
}
