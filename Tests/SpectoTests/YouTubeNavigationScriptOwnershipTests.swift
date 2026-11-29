import Foundation
import Testing
@testable import Specto

@Suite("YouTube navigation script ownership", .tags(.service))
struct YouTubeNavigationScriptOwnershipTests {
    @Test("Redirect script reinstall preserves the pending seek attempt id")
    func redirectReinstallPreservesPendingSeekAttempt() throws {
        let source = try String(
            contentsOfFile: #filePath.replacingOccurrences(
                of: "Tests/SpectoTests/YouTubeNavigationScriptOwnershipTests.swift",
                with: "Sources/Specto/Views/YouTube/YouTubeWatchWebView.swift"
            ),
            encoding: .utf8
        )

        #expect(source.contains(
            "pendingSeekAttemptID: self.pendingSeekAttemptIDsByGeneration[trackedNavigation.generation]"
        ))
    }
}
