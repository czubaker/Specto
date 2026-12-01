import Foundation
import Testing
@testable import Specto

@Suite("Music lyrics offset", .serialized, .tags(.service))
@MainActor
struct MusicLyricsOffsetTests {
    private let suiteName = "MusicLyricsOffsetTests.\(UUID().uuidString)"

    private func makeOffset() throws -> (MusicLyricsOffset, UserDefaults) {
        let defaults = try #require(UserDefaults(suiteName: self.suiteName))
        return (MusicLyricsOffset(offsets: YouTubeLyricsOffsets(defaults: defaults)), defaults)
    }

    @Test("An offset is saved per song and comes back with it")
    func offsetIsSavedPerSong() throws {
        let (offset, defaults) = try self.makeOffset()
        defer { defaults.removePersistentDomain(forName: self.suiteName) }

        offset.load(for: "song-a")
        offset.set(1.5)
        offset.load(for: "song-b")
        #expect(offset.seconds == 0)

        offset.load(for: "song-a")
        #expect(offset.seconds == 1.5)
        #expect(offset.milliseconds == 1500)
    }

    @Test("Offsets step by half a second within a minute either way")
    func offsetIsSteppedAndBounded() throws {
        let (offset, defaults) = try self.makeOffset()
        defer { defaults.removePersistentDomain(forName: self.suiteName) }
        offset.load(for: "song-a")

        offset.set(0.7)
        #expect(offset.seconds == 0.5)
        offset.set(-75)
        #expect(offset.seconds == -60)
        offset.set(90)
        #expect(offset.seconds == 60)
    }
}
