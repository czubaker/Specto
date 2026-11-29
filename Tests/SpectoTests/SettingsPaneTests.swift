import Testing
@testable import Specto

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

    @Test("A selected pane that goes away falls back to General")
    func fallsBackToGeneral() {
        let musicOnly = SettingsPane.available(appMode: .musicOnly, hasIntelligence: true)
        #expect(SettingsPane.shown(.youtube, in: musicOnly) == .general)
        #expect(SettingsPane.shown(.music, in: musicOnly) == .music)
        #expect(SettingsPane.shown(.intelligence, in: SettingsPane.available(appMode: .both, hasIntelligence: false)) == .general)
    }

    @Test("Every pane has a tab name, a symbol for More, and its own identifier")
    func tabs() {
        for pane in SettingsPane.allCases {
            #expect(!pane.displayName.isEmpty)
            #expect(!pane.icon.isEmpty)
        }
        let identifiers = SettingsPane.allCases.map(AccessibilityID.Settings.tab(for:))
        #expect(Set(identifiers).count == SettingsPane.allCases.count)
        #expect(AccessibilityID.Settings.tab(for: .youtube) == "settings.youtube")
    }

    @Test("Every pane's tab fits the Settings window's toolbar in English, More only past it")
    @MainActor
    func everyPaneFitsTheToolbar() {
        let titles = ["General", "Music", "YouTube", "Equalizer", "Integrations", "Intelligence", "Extensions"]
        let maxWidth = SettingsLayout.tabBarMaxWidth
        // More than the centered capsule would have: it may start just past
        // the window buttons.
        let centered = ToolbarTabBarLayout.maxWidth(
            windowWidth: SettingsLayout.width,
            leadingExtent: SettingsLayout.windowButtonsExtent,
            trailingExtent: 0
        )
        #expect(maxWidth > centered, "max \(maxWidth), centered \(centered)")
        #expect(maxWidth <= SettingsLayout.width - SettingsLayout.windowButtonsExtent)
        #expect(ToolbarTabBarLayout.visibleCount(titles: titles, moreTitle: "More", maxWidth: maxWidth) == titles.count)
        // A narrower window would put the last panes in More rather than
        // squeeze them.
        #expect(ToolbarTabBarLayout.visibleCount(titles: titles, moreTitle: "More", maxWidth: 400) < titles.count)
    }
}
