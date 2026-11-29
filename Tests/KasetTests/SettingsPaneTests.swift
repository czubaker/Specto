import Testing
@testable import Kaset

@Suite("SettingsPane")
struct SettingsPaneTests {
    @Test
    func listsEveryPaneWhenBothSourcesShow() {
        #expect(SettingsPane.available(appMode: .both, hasIntelligence: true) == SettingsPane.allCases)
    }

    @Test
    func dropsTheSourceTheAppModeHides() {
        let youtubeOnly = SettingsPane.available(appMode: .youtubeOnly, hasIntelligence: true)
        #expect(!youtubeOnly.contains(.music))
        #expect(youtubeOnly.contains(.youtube))

        let musicOnly = SettingsPane.available(appMode: .musicOnly, hasIntelligence: true)
        #expect(musicOnly.contains(.music))
        #expect(!musicOnly.contains(.youtube))
    }

    @Test
    func dropsIntelligenceWhereItIsUnavailable() {
        let panes = SettingsPane.available(appMode: .both, hasIntelligence: false)
        #expect(!panes.contains(.intelligence))
        #expect(panes.first == .general)
        #expect(panes.last == .extensions)
    }
}
