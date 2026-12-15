import Foundation
import Testing
@testable import Specto

/// Tests for SettingsManager.
@Suite(.serialized, .tags(.service))
@MainActor
struct SettingsManagerTests {
    // Note: These tests use a fresh UserDefaults domain to avoid affecting real settings

    // MARK: - LaunchPage Tests

    @Test("LaunchPage has correct display names")
    func launchPageDisplayNames() {
        #expect(SettingsManager.LaunchPage.home.displayName == "Home")
        #expect(SettingsManager.LaunchPage.explore.displayName == "Explore")
        #expect(SettingsManager.LaunchPage.charts.displayName == "Charts")
        #expect(SettingsManager.LaunchPage.moodsAndGenres.displayName == "Moods & Genres")
        #expect(SettingsManager.LaunchPage.newReleases.displayName == "New Releases")
        #expect(SettingsManager.LaunchPage.likedMusic.displayName == "Liked Music")
        #expect(SettingsManager.LaunchPage.playlists.displayName == "Playlists")
        #expect(SettingsManager.LaunchPage.lastUsed.displayName == "Last Used")
    }

    @Test("LaunchPage rawValues are valid")
    func launchPageRawValues() {
        for page in SettingsManager.LaunchPage.allCases {
            // Verify roundtrip through rawValue
            let restored = SettingsManager.LaunchPage(rawValue: page.rawValue)
            #expect(restored == page)
        }
    }

    @Test("LaunchPage identifiers are unique")
    func launchPageIdentifiersUnique() {
        let ids = SettingsManager.LaunchPage.allCases.map(\.id)
        let uniqueIds = Set(ids)
        #expect(ids.count == uniqueIds.count)
    }

    @Test("LaunchPage converts to NavigationItem")
    func launchPageNavigationItem() {
        #expect(SettingsManager.LaunchPage.home.navigationItem == .home)
        #expect(SettingsManager.LaunchPage.explore.navigationItem == .explore)
        #expect(SettingsManager.LaunchPage.charts.navigationItem == .charts)
        #expect(SettingsManager.LaunchPage.moodsAndGenres.navigationItem == .moodsAndGenres)
        #expect(SettingsManager.LaunchPage.newReleases.navigationItem == .newReleases)
        #expect(SettingsManager.LaunchPage.likedMusic.navigationItem == .likedMusic)
        #expect(SettingsManager.LaunchPage.playlists.navigationItem == .library)
        #expect(SettingsManager.LaunchPage.lastUsed.navigationItem == .home) // Fallback
    }

    // MARK: - Default Values Tests

    @Test("Default showNowPlayingNotifications is true")
    func defaultShowNowPlayingNotifications() {
        // Access the shared instance to check its default
        // Note: This tests the expected default value. May fail if user has modified UserDefaults.
        let manager = SettingsManager.shared
        #expect(manager.showNowPlayingNotifications == true)
    }

    @Test("Default hapticFeedbackEnabled is true")
    func defaultHapticFeedbackEnabled() {
        let manager = SettingsManager.shared
        #expect(manager.hapticFeedbackEnabled == true)
    }

    @Test("Default rememberPlaybackSettings is false")
    func defaultRememberPlaybackSettings() {
        let manager = SettingsManager.shared
        #expect(manager.rememberPlaybackSettings == false)
    }

    @Test("Leaving a playing video shrinks it into the player bar unless changed")
    func leaveVideoBehaviorDefaultsToShrink() throws {
        let suiteName = "SettingsManagerTests.leaveVideo.default.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SettingsManager.loadYouTubeLeaveVideoBehavior(from: defaults) == .shrinkIntoPlayerBar)
    }

    @Test(
        "The earlier pop-out toggle carries over: on pops out, off stops",
        arguments: [(true, YouTubeLeaveVideoBehavior.popOutToWindow), (false, .stop)]
    )
    func leaveVideoBehaviorMigratesTheToggle(legacy: Bool, expected: YouTubeLeaveVideoBehavior) throws {
        let suiteName = "SettingsManagerTests.leaveVideo.legacy.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(legacy, forKey: SettingsManager.Keys.popOutVideoOnNavigateAway)

        #expect(SettingsManager.loadYouTubeLeaveVideoBehavior(from: defaults) == expected)
    }

    @Test("A saved choice wins over the earlier toggle")
    func leaveVideoBehaviorPrefersTheSavedChoice() throws {
        let suiteName = "SettingsManagerTests.leaveVideo.saved.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(false, forKey: SettingsManager.Keys.popOutVideoOnNavigateAway)
        defaults.set(YouTubeLeaveVideoBehavior.shrinkIntoPlayerBar.rawValue, forKey: SettingsManager.Keys.youtubeLeaveVideoBehavior)

        #expect(SettingsManager.loadYouTubeLeaveVideoBehavior(from: defaults) == .shrinkIntoPlayerBar)
    }

    @Test("An unknown saved choice falls back to the earlier toggle, then the standard one")
    func leaveVideoBehaviorIgnoresUnknownValues() {
        #expect(YouTubeLeaveVideoBehavior.load(stored: "minimize", legacyPopOut: true) == .popOutToWindow)
        #expect(YouTubeLeaveVideoBehavior.load(stored: "minimize", legacyPopOut: nil) == .shrinkIntoPlayerBar)
        #expect(YouTubeLeaveVideoBehavior.load(stored: nil, legacyPopOut: nil) == YouTubeLeaveVideoBehavior.standard)
    }

    @Test("The leave-video choice persists to UserDefaults")
    func leaveVideoBehaviorPersists() {
        let manager = SettingsManager.shared
        let originalValue = manager.youtubeLeaveVideoBehavior
        defer {
            manager.youtubeLeaveVideoBehavior = originalValue
        }

        for behavior in YouTubeLeaveVideoBehavior.allCases {
            manager.youtubeLeaveVideoBehavior = behavior
            #expect(UserDefaults.standard.string(forKey: SettingsManager.Keys.youtubeLeaveVideoBehavior) == behavior.rawValue)
        }
    }

    @Test("Swipe to Go Back is on unless turned off")
    func swipeToGoBackLoading() throws {
        let suiteName = "SettingsManagerTests.swipeToGoBack.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SettingsManager.loadSwipeToGoBackEnabled(from: defaults) == true)

        defaults.set(false, forKey: SettingsManager.Keys.swipeToGoBackEnabled)
        #expect(SettingsManager.loadSwipeToGoBackEnabled(from: defaults) == false)

        defaults.set(true, forKey: SettingsManager.Keys.swipeToGoBackEnabled)
        #expect(SettingsManager.loadSwipeToGoBackEnabled(from: defaults) == true)
    }

    @Test("Player bar layouts load the standard one until a saved one exists")
    func playerBarLayoutLoading() throws {
        let suiteName = "SettingsManagerTests.playerBar.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let key = SettingsManager.Keys.youtubePlayerBar

        #expect(SettingsManager.loadPlayerBar(forKey: key, from: defaults, standard: .standard) == PlayerBarConfiguration<YouTubePlayerBarItem>.standard)

        var custom = PlayerBarConfiguration<YouTubePlayerBarItem>.standard
        custom.add(.channelInfo, to: .leading, at: 0)
        custom.add(.space, to: .center)
        SettingsManager.save(custom, forKey: key, to: defaults)
        #expect(SettingsManager.loadPlayerBar(forKey: key, from: defaults, standard: .standard) == custom)

        defaults.set(Data("not json".utf8), forKey: key)
        #expect(SettingsManager.loadPlayerBar(forKey: key, from: defaults, standard: .standard) == PlayerBarConfiguration<YouTubePlayerBarItem>.standard)
    }

    @Test("Missing showYouTubeControlsOnVideo value loads as false")
    func missingShowYouTubeControlsOnVideoLoadsAsFalse() throws {
        let suiteName = "SettingsManagerTests.showYouTubeControlsOnVideo.missing.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.removePersistentDomain(forName: suiteName)

        #expect(SettingsManager.loadShowYouTubeControlsOnVideo(from: defaults) == false)
    }

    @Test("Stored true showYouTubeControlsOnVideo value loads as true")
    func storedTrueShowYouTubeControlsOnVideoLoadsAsTrue() throws {
        let suiteName = "SettingsManagerTests.showYouTubeControlsOnVideo.true.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: SettingsManager.Keys.showYouTubeControlsOnVideo)

        #expect(SettingsManager.loadShowYouTubeControlsOnVideo(from: defaults) == true)
    }

    @Test("showYouTubeControlsOnVideo persists to UserDefaults")
    func showYouTubeControlsOnVideoPersists() {
        let manager = SettingsManager.shared
        let originalValue = manager.showYouTubeControlsOnVideo
        defer {
            manager.showYouTubeControlsOnVideo = originalValue
        }

        manager.showYouTubeControlsOnVideo = true
        #expect(UserDefaults.standard.bool(forKey: SettingsManager.Keys.showYouTubeControlsOnVideo) == true)

        manager.showYouTubeControlsOnVideo = false
        #expect(UserDefaults.standard.bool(forKey: SettingsManager.Keys.showYouTubeControlsOnVideo) == false)
    }

    @Test("Missing keepYouTubeVideoOnTop value loads as false")
    func missingKeepYouTubeVideoOnTopLoadsAsFalse() throws {
        let suiteName = "SettingsManagerTests.keepYouTubeVideoOnTop.missing.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.removePersistentDomain(forName: suiteName)

        #expect(SettingsManager.loadKeepYouTubeVideoOnTop(from: defaults) == false)
    }

    @Test("Stored true keepYouTubeVideoOnTop value loads as true")
    func storedTrueKeepYouTubeVideoOnTopLoadsAsTrue() throws {
        let suiteName = "SettingsManagerTests.keepYouTubeVideoOnTop.true.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(true, forKey: SettingsManager.Keys.keepYouTubeVideoOnTop)

        #expect(SettingsManager.loadKeepYouTubeVideoOnTop(from: defaults) == true)
    }

    @Test("Stored false keepYouTubeVideoOnTop value loads as false")
    func storedFalseKeepYouTubeVideoOnTopLoadsAsFalse() throws {
        let suiteName = "SettingsManagerTests.keepYouTubeVideoOnTop.false.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        defaults.set(false, forKey: SettingsManager.Keys.keepYouTubeVideoOnTop)

        #expect(SettingsManager.loadKeepYouTubeVideoOnTop(from: defaults) == false)
    }

    @Test("keepYouTubeVideoOnTop persists to shared UserDefaults")
    func keepYouTubeVideoOnTopPersists() {
        let manager = SettingsManager.shared
        let defaults = UserDefaults.standard
        let key = SettingsManager.Keys.keepYouTubeVideoOnTop
        let originalValue = manager.keepYouTubeVideoOnTop
        let originalStoredObject = defaults.object(forKey: key)

        defer {
            manager.keepYouTubeVideoOnTop = originalValue
            if let originalStoredObject {
                defaults.set(originalStoredObject, forKey: key)
            } else {
                defaults.removeObject(forKey: key)
            }
        }

        manager.keepYouTubeVideoOnTop = true
        #expect(defaults.object(forKey: key) as? Bool == true)

        manager.keepYouTubeVideoOnTop = false
        #expect(defaults.object(forKey: key) as? Bool == false)
    }

    @Test("Disabling rememberPlaybackSettings clears persisted values")
    func disablingRememberPlaybackSettingsClearsValues() {
        let manager = SettingsManager.shared
        let shuffleKey = "playerShuffleEnabled"
        let repeatKey = "playerRepeatMode"

        // Set up some persisted values
        UserDefaults.standard.set(true, forKey: shuffleKey)
        UserDefaults.standard.set("all", forKey: repeatKey)

        // Enable then disable the setting
        manager.rememberPlaybackSettings = true
        manager.rememberPlaybackSettings = false

        // Verify values are cleared
        #expect(UserDefaults.standard.object(forKey: shuffleKey) == nil)
        #expect(UserDefaults.standard.object(forKey: repeatKey) == nil)
    }

    @Test("Content languages expose stable API codes in locale-code order")
    func contentLanguagesExposeAPICodesInLocaleCodeOrder() {
        // Chinese and Belarusian Łacinka are identified by script rather than
        // region, matching Apple's localization identifiers, so these three are
        // not ISO 639-1 codes.
        let expectedCodes = [
            "ar", "be", "be-Latn", "cs", "de", "en", "es", "fr", "id", "it", "ja", "ko", "nl", "pl", "pt", "sv",
            "tr", "uk", "zh-Hans", "zh-Hant",
        ]
        let languages = SettingsManager.ContentLanguage.allCases

        #expect(languages.first == .system)
        #expect(languages.dropFirst().compactMap(\.languageCode) == expectedCodes)
    }

    /// Every other locale sends its bundle code straight through as the
    /// InnerTube `hl` value. Chinese was the case most likely to need a
    /// separate mapping, and a probe against the live API confirmed it does
    /// not — so an accidental divergence should fail here.
    @Test("Chinese content languages send their bundle code as the API code")
    func chineseContentLanguagesSendBundleCodeAsAPICode() {
        #expect(SettingsManager.ContentLanguage.simplifiedChinese.apiLanguageCode == "zh-Hans")
        #expect(SettingsManager.ContentLanguage.traditionalChinese.apiLanguageCode == "zh-Hant")
    }

    /// YouTube and YouTube Music answer `hl=be` in Belarusian but reject
    /// `hl=be-Latn` with HTTP 400, so Łacinka changes only Specto's own UI.
    @Test("Belarusian content languages send be as the API code")
    func belarusianContentLanguagesSendBelarusianAPICode() {
        #expect(SettingsManager.ContentLanguage.belarusian.apiLanguageCode == "be")
        #expect(SettingsManager.ContentLanguage.belarusianLatin.apiLanguageCode == "be")
        #expect(SettingsManager.ContentLanguage.belarusian.languageCode == "be")
        #expect(SettingsManager.ContentLanguage.belarusianLatin.languageCode == "be-Latn")
        #expect(SettingsManager.ContentLanguage.belarusianLatin.locale.language.script?.identifier == "Latn")
    }

    @Test(
        "A saved language Specto no longer offers falls back to System Default",
        arguments: ["russian", "ru", "", "unknown"]
    )
    func removedStoredContentLanguageFallsBackToSystem(rawValue: String) {
        #expect(SettingsManager.ContentLanguage.stored(rawValue: rawValue) == .system)
    }

    @Test("Saved languages that still exist are kept")
    func storedContentLanguageKeepsOfferedLanguages() {
        #expect(SettingsManager.ContentLanguage.stored(rawValue: nil) == .system)
        #expect(SettingsManager.ContentLanguage.stored(rawValue: "belarusian") == .belarusian)
        #expect(SettingsManager.ContentLanguage.stored(rawValue: "belarusianLatin") == .belarusianLatin)
        #expect(SettingsManager.ContentLanguage.stored(rawValue: "ukrainian") == .ukrainian)
    }

    /// A Russian system language must not reach YouTube either: System Default
    /// takes the next preferred language, as the UI's bundle lookup does.
    @Test(
        "System content language skips Russian for the next preferred language",
        arguments: [
            ("ru-RU", ["ru-RU", "be-BY", "en-US"], "be"),
            ("ru", ["ru", "ru-BY", "uk-UA"], "uk"),
            ("ru-CZ", ["ru-CZ", "zh-Hant-TW"], "zh-Hant"),
            ("ru-RU", ["ru-RU", "fi-FI", "cs-CZ"], "cs"),
            ("ru-RU", ["ru-RU", "be-Latn-BY"], "be"),
            ("ru-RU", ["ru-RU", "fi-FI"], "en"),
            ("ru-RU", ["ru-RU"], "en"),
            ("ru-RU", [], "en"),
        ]
    )
    func systemContentLanguageSkipsRussian(
        localeIdentifier: String,
        preferredLanguages: [String],
        expectedCode: String
    ) {
        let locale = Locale(identifier: localeIdentifier)
        let code = SettingsManager.ContentLanguage.system.apiLanguageCode(
            for: locale,
            preferredLanguages: preferredLanguages
        )

        #expect(code == expectedCode)
    }

    @Test("System locale replaces a Russian language and keeps the region")
    func systemLocaleSkipsRussian() {
        let locale = SettingsManager.ContentLanguage.systemLocale(
            Locale(identifier: "ru_RU"),
            preferredLanguages: ["ru-RU", "be-BY"]
        )

        #expect(locale.language.languageCode?.identifier == "be")
        #expect(locale.region?.identifier == "RU")
        #expect(
            SettingsManager.ContentLanguage.systemLocale(Locale(identifier: "ru_CZ"), preferredLanguages: [])
                .language.languageCode?.identifier == "en"
        )
    }

    @Test("System locale skips languages Specto doesn't ship")
    func systemLocaleSkipsUnshippedLanguages() {
        let locale = SettingsManager.ContentLanguage.systemLocale(
            Locale(identifier: "ru_RU"),
            preferredLanguages: ["ru-RU", "fi-FI", "cs-CZ"]
        )

        #expect(locale.language.languageCode?.identifier == "cs")
        #expect(locale.region?.identifier == "RU")
    }

    @Test("System locale keeps every other system language")
    func systemLocaleKeepsOfferedLanguage() {
        let current = Locale(identifier: "cs_CZ")

        #expect(SettingsManager.ContentLanguage.systemLocale(current, preferredLanguages: ["ru-RU"]) == current)
    }

    @Test("System content language ignores preferred languages when the system language is offered")
    func systemContentLanguageUsesOfferedSystemLanguage() {
        let code = SettingsManager.ContentLanguage.system.apiLanguageCode(
            for: Locale(identifier: "be-BY"),
            preferredLanguages: ["uk-UA"]
        )

        #expect(code == "be")
    }

    @Test("System content language delegates to the current locale")
    func systemContentLanguageDelegatesToCurrentLocale() {
        let expectedCode = SettingsManager.ContentLanguage.system.apiLanguageCode(for: Locale.current)
        #expect(SettingsManager.ContentLanguage.system.apiLanguageCode == expectedCode)
    }

    @Test(
        "System content language uses the language code for non-Chinese locales",
        arguments: [
            ("fr-FR", "fr"),
            ("pt-BR", "pt"),
        ]
    )
    func systemContentLanguageUsesLanguageCode(localeIdentifier: String, expectedCode: String) {
        let locale = Locale(identifier: localeIdentifier)

        #expect(SettingsManager.ContentLanguage.system.apiLanguageCode(for: locale) == expectedCode)
    }

    @Test("System content language falls back to English without a language code")
    func systemContentLanguageFallsBackToEnglish() {
        let localeWithoutLanguageCode = Locale(identifier: "")

        #expect(SettingsManager.ContentLanguage.system.apiLanguageCode(for: localeWithoutLanguageCode) == "en")
    }

    @Test(
        "System content language preserves the inferred Chinese script",
        arguments: [
            ("zh-CN", "zh-Hans"),
            ("zh-TW", "zh-Hant"),
            ("zh-HK", "zh-Hant"),
        ]
    )
    func systemContentLanguagePreservesChineseScript(localeIdentifier: String, expectedCode: String) {
        let locale = Locale(identifier: localeIdentifier)

        #expect(SettingsManager.ContentLanguage.system.apiLanguageCode(for: locale) == expectedCode)
    }

    @Test("Changing content language invalidates API cache and updates localization bundle")
    func changingContentLanguageInvalidatesCacheAndUpdatesLocalizationBundle() {
        let manager = SettingsManager.shared
        let originalLanguage = manager.contentLanguage

        defer {
            APICache.shared.invalidateAll()
            manager.contentLanguage = originalLanguage
        }

        manager.contentLanguage = .english
        APICache.shared.set(key: "browse:test-home", data: ["title": "Home"], ttl: 60)

        #expect(APICache.shared.get(key: "browse:test-home") != nil)

        manager.contentLanguage = .korean

        #expect(APICache.shared.get(key: "browse:test-home") == nil)
        #expect(AppLocalization.bundle.localizedString(forKey: "Home", value: nil, table: nil) == "홈")
    }

    // MARK: - Launch Page Tests

    @Test("The app opens on the page picked in Settings, and YouTube on its Home")
    func launchTabsFollowThePickedPage() {
        let manager = SettingsManager.shared
        let originalPage = manager.defaultLaunchPage
        let originalMusicTab = manager.lastUsedMusicTab
        let originalYouTubeTab = manager.lastUsedYouTubeTab
        defer {
            manager.defaultLaunchPage = originalPage
            manager.lastUsedMusicTab = originalMusicTab
            manager.lastUsedYouTubeTab = originalYouTubeTab
        }

        manager.defaultLaunchPage = .explore
        manager.lastUsedMusicTab = .charts
        manager.lastUsedYouTubeTab = .subscriptions

        #expect(manager.launchNavigationItem == .explore)
        #expect(manager.launchYouTubeNavigationItem == .home)
    }

    @Test("Last Used opens each source on the tab last on screen")
    func lastUsedOpensTheLastTabs() {
        let manager = SettingsManager.shared
        let originalPage = manager.defaultLaunchPage
        let originalMusicTab = manager.lastUsedMusicTab
        let originalYouTubeTab = manager.lastUsedYouTubeTab
        defer {
            manager.defaultLaunchPage = originalPage
            manager.lastUsedMusicTab = originalMusicTab
            manager.lastUsedYouTubeTab = originalYouTubeTab
        }

        manager.defaultLaunchPage = .lastUsed
        manager.lastUsedMusicTab = .history
        manager.lastUsedYouTubeTab = .subscriptions

        #expect(manager.launchNavigationItem == .history)
        #expect(manager.launchYouTubeNavigationItem == .subscriptions)

        // Nothing kept yet, or Search, which is not a tab: Home.
        manager.lastUsedMusicTab = nil
        manager.lastUsedYouTubeTab = .search
        #expect(manager.launchNavigationItem == .home)
        #expect(manager.launchYouTubeNavigationItem == .home)
    }

    // MARK: - launchNavigationItem Tests

    @Test("launchNavigationItem returns correct item")
    func launchNavigationItemReturnsCorrect() {
        let manager = SettingsManager.shared
        let originalPage = manager.defaultLaunchPage

        manager.defaultLaunchPage = .likedMusic

        #expect(manager.launchNavigationItem == .likedMusic)

        // Restore
        manager.defaultLaunchPage = originalPage
    }

    // MARK: - MediaControlStyle Tests

    @Test("MediaControlStyle has correct display names")
    func mediaControlStyleDisplayNames() {
        #expect(SettingsManager.MediaControlStyle.skipForwardBackward.displayName == "Skip Forward/Backward")
        #expect(SettingsManager.MediaControlStyle.nextPreviousTrack.displayName == "Next/Previous Track")
    }

    @Test("MediaControlStyle rawValues roundtrip correctly")
    func mediaControlStyleRawValues() {
        for style in SettingsManager.MediaControlStyle.allCases {
            let restored = SettingsManager.MediaControlStyle(rawValue: style.rawValue)
            #expect(restored == style)
        }
    }

    @Test("MediaControlStyle identifiers are unique")
    func mediaControlStyleIdentifiersUnique() {
        let ids = SettingsManager.MediaControlStyle.allCases.map(\.id)
        let uniqueIds = Set(ids)
        #expect(ids.count == uniqueIds.count)
    }

    @Test("Default mediaControlStyle is nextPreviousTrack")
    func defaultMediaControlStyle() {
        let manager = SettingsManager.shared
        #expect(manager.mediaControlStyle == .nextPreviousTrack)
    }

    // MARK: - PlaybackAudioQuality Tests

    @Test("PlaybackAudioQuality has correct display names")
    func playbackAudioQualityDisplayNames() {
        #expect(SettingsManager.PlaybackAudioQuality.auto.displayName == "Auto")
        #expect(SettingsManager.PlaybackAudioQuality.low.displayName == "Low")
        #expect(SettingsManager.PlaybackAudioQuality.normal.displayName == "Normal")
        #expect(SettingsManager.PlaybackAudioQuality.high.displayName == "High")
    }

    @Test("PlaybackAudioQuality rawValues roundtrip correctly")
    func playbackAudioQualityRawValues() {
        for quality in SettingsManager.PlaybackAudioQuality.allCases {
            let restored = SettingsManager.PlaybackAudioQuality(rawValue: quality.rawValue)
            #expect(restored == quality)
        }
    }

    @Test("PlaybackAudioQuality identifiers are unique")
    func playbackAudioQualityIdentifiersUnique() {
        let ids = SettingsManager.PlaybackAudioQuality.allCases.map(\.id)
        let uniqueIds = Set(ids)
        #expect(ids.count == uniqueIds.count)
    }

    @Test("PlaybackAudioQuality has all expected cases")
    func playbackAudioQualityAllCasesCovered() {
        #expect(SettingsManager.PlaybackAudioQuality.allCases.count == 4)
    }

    // MARK: - All Cases Coverage

    @Test("All LaunchPage cases are covered")
    func allLaunchPageCasesCovered() {
        // Verify we have the expected number of cases
        #expect(SettingsManager.LaunchPage.allCases.count == 8)
    }
}
