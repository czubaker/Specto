import Testing
@testable import Specto

// MARK: - MusicPageRefreshTests

@Suite("MusicPageRefresh", .tags(.model))
struct MusicPageRefreshTests {
    @Test("Refresh goes to the pushed page on top, else to the section's page")
    func target() {
        // A root page alone.
        #expect(MusicPageRefresh.targetIndex(isPushedPage: [false], isPushedPageOnScreen: false) == 0)
        // A pushed page with a refresh covers it.
        #expect(MusicPageRefresh.targetIndex(isPushedPage: [false, true], isPushedPageOnScreen: true) == 1)
        // A pushed page without one: nothing to refresh.
        #expect(MusicPageRefresh.targetIndex(isPushedPage: [false], isPushedPageOnScreen: true) == nil)
        // The page that came on screen last wins.
        #expect(MusicPageRefresh.targetIndex(isPushedPage: [true, false, true], isPushedPageOnScreen: true) == 2)
        #expect(MusicPageRefresh.targetIndex(isPushedPage: [], isPushedPageOnScreen: false) == nil)
    }
}
