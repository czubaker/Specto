import Foundation
import Testing
@testable import Specto

/// The Guest's plays are recorded once per track change, only while the Guest
/// is active (ADR-0069).
@Suite(.serialized, .tags(.service))
@MainActor
struct GuestHistoryRecorderTests {
    private func song(_ id: String) -> Song {
        Song(id: id, title: "Song \(id)", artists: [Artist(id: "artist", name: "Artist")], videoId: id)
    }

    private func waitUntil(_ condition: () -> Bool) async -> Bool {
        for _ in 0 ..< 200 {
            if condition() {
                return true
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return condition()
    }

    /// Lets pending observation callbacks run.
    private func settle() async {
        try? await Task.sleep(for: .milliseconds(100))
    }

    @Test("A play is recorded once per track, not on pause and resume")
    func recordsOncePerTrack() async {
        let authService = AuthService(webKitManager: MockWebKitManager())
        await authService.checkLoginStatus()
        #expect(authService.usesGuestLibrary)
        let player = PlayerService()
        let library = GuestLibrary(store: GuestLibraryStore(directory: nil))
        let recorder = GuestHistoryRecorder(playerService: player, authService: authService, library: library)
        recorder.start()

        player.currentTrack = self.song("a")
        await self.settle()
        #expect(library.historyEntries.isEmpty)

        player.state = .playing
        #expect(await self.waitUntil { library.historyEntries.count == 1 })

        player.state = .paused
        await self.settle()
        player.state = .playing
        await self.settle()
        #expect(library.historyEntries.map(\.song.videoId) == ["a"])

        player.currentTrack = self.song("b")
        #expect(await self.waitUntil { library.historyEntries.count == 2 })
        #expect(library.historyEntries.map(\.song.videoId) == ["b", "a"])
    }

    @Test("Nothing is recorded for a Google account")
    func skipsGoogleAccounts() async {
        let authService = AuthService(webKitManager: MockWebKitManager())
        authService.completeLogin(sapisid: "REDACTED")
        #expect(!authService.usesGuestLibrary)
        let player = PlayerService()
        let library = GuestLibrary(store: GuestLibraryStore(directory: nil))
        let recorder = GuestHistoryRecorder(playerService: player, authService: authService, library: library)
        recorder.start()

        player.currentTrack = self.song("a")
        player.state = .playing
        await self.settle()

        #expect(library.historyEntries.isEmpty)
    }
}
