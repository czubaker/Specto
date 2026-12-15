#if os(macOS)
    import AppKit
#else
    import UIKit
#endif
import Foundation
import Observation
import SwiftUI

// MARK: - SettingsManager

/// Manages user preferences persisted via UserDefaults.
@MainActor
@Observable
final class SettingsManager {
    static let shared = SettingsManager()
    nonisolated static let defaultAmbientBackdropStyle: AmbientBackdropStyle = .soft

    // MARK: - Settings Keys

    enum Keys {
        static let appearance = "settings.appearance"
        static let appSource = "settings.appSource"
        static let showNowPlayingNotifications = "settings.showNowPlayingNotifications"
        static let defaultLaunchPage = "settings.defaultLaunchPage"
        static let lastUsedMusicTab = "settings.lastUsedMusicTab"
        static let lastUsedYouTubeTab = "settings.lastUsedYouTubeTab"
        static let hapticFeedbackEnabled = "settings.hapticFeedbackEnabled"
        static let rememberPlaybackSettings = "settings.rememberPlaybackSettings"
        static let lastFMEnabled = "settings.lastFMEnabled"
        static let enabledServices = "settings.enabledServices"
        static let scrobblePercentThreshold = "settings.scrobblePercentThreshold"
        static let scrobbleMinSeconds = "settings.scrobbleMinSeconds"
        static let mediaControlStyle = "settings.mediaControlStyle"
        static let playbackAudioQuality = "settings.playbackAudioQuality"
        static let syncedLyricsEnabled = "settings.syncedLyricsEnabled"
        static let romanizationEnabled = "settings.romanizationEnabled"
        static let contentLanguage = "settings.contentLanguage"
        static let keepMiniPlayerOnTop = "settings.keepMiniPlayerOnTop"
        static let keepYouTubeVideoOnTop = "settings.keepYouTubeVideoOnTop"
        static let smartShuffleEnabled = "settings.smartShuffleEnabled"
        static let smartShuffleSuggestEveryN = "settings.smartShuffleSuggestEveryN"
        static let smartShuffleBurst = "settings.smartShuffleBurst"
        static let smartShuffleSuggestionsAhead = "settings.smartShuffleSuggestionsAhead"
        static let ambientBackdropEnabled = "settings.ambientBackdropEnabled"
        static let ambientBackdropStyle = "settings.ambientBackdropStyle"
        static let youtubeDarkTheme = "settings.youtube.darkTheme"
        /// The earlier on/off toggle for leaving a playing video; read once to
        /// carry the choice over to `youtubeLeaveVideoBehavior`.
        static let popOutVideoOnNavigateAway = "settings.popOutVideoOnNavigateAway"
        static let youtubeLeaveVideoBehavior = "settings.youtube.leaveVideoBehavior"
        static let sponsorBlockEnabled = "settings.youtube.sponsorBlock.enabled"
        static let sponsorBlockCategories = "settings.youtube.sponsorBlock.categories"
        static let youtubeLighterPlayer = "settings.youtube.lighterPlayer"
        static let showYouTubeControlsOnVideo = "settings.showYouTubeControlsOnVideo"
        static let swipeToGoBackEnabled = "settings.swipeToGoBackEnabled"
        static let musicPlayerBar = "settings.playerBar.music"
        static let youtubePlayerBar = "settings.playerBar.youtube"
        static let youtubeGridZoom = "settings.youtubeGridZoom"
        static let youtubePlayerBarDetails = "settings.playerBar.youtubeDetails"
        static let youtubeWatchPage = "settings.youtubeWatchPage"
        /// The YouTube sidebar's order from before the tabs; read once to
        /// carry a rearranged sidebar over to them, and otherwise left alone.
        static let youtubeSidebarOrder = "settings.youtubeSidebarOrder"
        static let musicTabs = "settings.tabs.music"
        static let youtubeTabs = "settings.tabs.youtube"
        static let discordRichPresenceEnabled = "settings.discord.richPresence.enabled"
        static let appMode = "settings.appMode"
        static let youtubeAutoplayEnabled = "settings.youtube.autoplay.enabled"
        static let youtubeLyricsAutoFind = "settings.youtube.lyrics.autoFind"
        static let accentColorHex = "settings.accentColorHex"
        #if DEBUG
            static let useLegacyMacOS15UI = "settings.debug.useLegacyMacOS15UI"
        #endif
    }

    // MARK: - Launch Page Options

    /// Available pages to launch the app with.
    enum LaunchPage: String, CaseIterable, Identifiable {
        case home
        case explore
        case charts
        case moodsAndGenres
        case newReleases
        case likedMusic
        case playlists
        case lastUsed

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .home: String(localized: "Home")
            case .explore: String(localized: "Explore")
            case .charts: String(localized: "Charts")
            case .moodsAndGenres: String(localized: "Moods & Genres")
            case .newReleases: String(localized: "New Releases")
            case .likedMusic: String(localized: "Liked Music")
            case .playlists: String(localized: "Playlists")
            case .lastUsed: String(localized: "Last Used")
            }
        }

        /// Converts LaunchPage to NavigationItem for navigation.
        var navigationItem: NavigationItem {
            switch self {
            case .home: .home
            case .explore: .explore
            case .charts: .charts
            case .moodsAndGenres: .moodsAndGenres
            case .newReleases: .newReleases
            case .likedMusic: .likedMusic
            case .playlists: .library
            case .lastUsed: .home // Fallback: the tab comes from lastUsedMusicTab
            }
        }
    }

    // MARK: - Media Control Style

    /// Controls which buttons appear in the Now Playing widget (Control Center).
    enum MediaControlStyle: String, CaseIterable, Identifiable {
        case skipForwardBackward
        case nextPreviousTrack

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .skipForwardBackward: String(localized: "Skip Forward/Backward")
            case .nextPreviousTrack: String(localized: "Next/Previous Track")
            }
        }
    }

    // MARK: - Playback Audio Quality

    /// Preferred audio quality for playback through the YouTube Music WebView.
    enum PlaybackAudioQuality: String, CaseIterable, Identifiable {
        case auto
        case low
        case normal
        case high

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .auto: String(localized: "Auto")
            case .low: String(localized: "Low")
            case .normal: String(localized: "Normal")
            case .high: String(localized: "High")
            }
        }
    }

    // MARK: - Settings Properties

    /// App-wide light/dark override; `.system` follows macOS.
    var appearance: AppAppearance {
        didSet {
            guard self.appearance != oldValue else { return }
            UserDefaults.standard.set(self.appearance.rawValue, forKey: Keys.appearance)
            #if os(macOS)
                self.appearance.apply()
            #endif
        }
    }

    /// The active content source (YouTube Music or regular YouTube).
    var appSource: AppSource {
        didSet {
            // A mode that shows one experience keeps the app on it.
            if let forced = self.appMode.forcedSource, self.appSource != forced {
                self.appSource = forced
                return
            }
            UserDefaults.standard.set(self.appSource.rawValue, forKey: Keys.appSource)
        }
    }

    /// Whether a finished YouTube video counts down to the next related video
    /// and plays it. Off by default; YouTube's own autonav stays off.
    var youtubeAutoplayEnabled: Bool = UserDefaults.standard.object(forKey: Keys.youtubeAutoplayEnabled) as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(self.youtubeAutoplayEnabled, forKey: Keys.youtubeAutoplayEnabled)
        }
    }

    /// Whether the watch page looks up every video's lyrics on LRCLib by
    /// itself. Off by default: lyrics are looked up when asked.
    var youtubeLyricsAutoFind: Bool = UserDefaults.standard.object(forKey: Keys.youtubeLyricsAutoFind) as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(self.youtubeLyricsAutoFind, forKey: Keys.youtubeLyricsAutoFind)
        }
    }

    /// Which experiences the app shows (General → Show).
    var appMode: AppMode = SettingsManager.loadAppMode(from: .standard) {
        didSet {
            UserDefaults.standard.set(self.appMode.rawValue, forKey: Keys.appMode)
            if let forced = self.appMode.forcedSource, self.appSource != forced {
                self.appSource = forced
            }
        }
    }

    nonisolated static func loadAppMode(from defaults: UserDefaults) -> AppMode {
        defaults.string(forKey: Keys.appMode).flatMap(AppMode.init(rawValue:)) ?? .both
    }

    /// The app's accent: the root tint of every window, and the brand color
    /// of Specto's own controls (`PackageResourceLookup.brandAccent`). Stored
    /// as sRGB `#RRGGBB` only while it differs from the brand color.
    var accentColor: Color = SettingsManager.loadAccentColor(from: .standard) {
        didSet {
            let hex = Self.hex(from: self.accentColor)
            if hex == Self.hex(from: PackageResourceLookup.defaultBrandAccent) {
                UserDefaults.standard.removeObject(forKey: Keys.accentColorHex)
            } else {
                UserDefaults.standard.set(hex, forKey: Keys.accentColorHex)
            }
        }
    }

    var isUsingCustomAccent: Bool {
        Self.hex(from: self.accentColor) != Self.hex(from: PackageResourceLookup.defaultBrandAccent)
    }

    func resetAccentColor() {
        self.accentColor = PackageResourceLookup.defaultBrandAccent
    }

    nonisolated static func loadAccentColor(from defaults: UserDefaults) -> Color {
        defaults.string(forKey: Keys.accentColorHex).flatMap(self.color(fromHex:)) ?? PackageResourceLookup.defaultBrandAccent
    }

    /// `#RRGGBB` in sRGB.
    nonisolated static func hex(from color: Color) -> String {
        #if os(macOS)
            let srgb = NSColor(color).usingColorSpace(.sRGB) ?? PackageResourceLookup.brandAccentNSColor
            let red = Int((srgb.redComponent * 255).rounded())
            let green = Int((srgb.greenComponent * 255).rounded())
            let blue = Int((srgb.blueComponent * 255).rounded())
        #else
            // UIKit gives the components in extended sRGB, which can reach past 0 and 1.
            var redComponent: CGFloat = 0
            var greenComponent: CGFloat = 0
            var blueComponent: CGFloat = 0
            UIColor(color).getRed(&redComponent, green: &greenComponent, blue: &blueComponent, alpha: nil)
            let byte = { (component: CGFloat) in Int((min(max(component, 0), 1) * 255).rounded()) }
            let red = byte(redComponent)
            let green = byte(greenComponent)
            let blue = byte(blueComponent)
        #endif
        return String(format: "#%02X%02X%02X", red, green, blue)
    }

    nonisolated static func color(fromHex hex: String) -> Color? {
        var value = hex
        if value.hasPrefix("#") {
            value.removeFirst()
        }
        guard value.count == 6, let rgb = Int(value, radix: 16) else { return nil }
        return Color(
            .sRGB,
            red: Double((rgb >> 16) & 0xFF) / 255,
            green: Double((rgb >> 8) & 0xFF) / 255,
            blue: Double(rgb & 0xFF) / 255
        )
    }

    /// Whether to show system notifications when the track changes.
    var showNowPlayingNotifications: Bool {
        didSet {
            UserDefaults.standard.set(self.showNowPlayingNotifications, forKey: Keys.showNowPlayingNotifications)
        }
    }

    /// The default page to show when the app launches.
    var defaultLaunchPage: LaunchPage {
        didSet {
            UserDefaults.standard.set(self.defaultLaunchPage.rawValue, forKey: Keys.defaultLaunchPage)
        }
    }

    /// Whether haptic feedback is enabled.
    var hapticFeedbackEnabled: Bool {
        didSet {
            UserDefaults.standard.set(self.hapticFeedbackEnabled, forKey: Keys.hapticFeedbackEnabled)
        }
    }

    /// Whether to remember shuffle/repeat settings across app restarts.
    var rememberPlaybackSettings: Bool {
        didSet {
            UserDefaults.standard.set(self.rememberPlaybackSettings, forKey: Keys.rememberPlaybackSettings)
            // Clear stale values when setting is disabled to prevent unexpected restoration
            if !self.rememberPlaybackSettings {
                UserDefaults.standard.removeObject(forKey: "playerShuffleEnabled")
                UserDefaults.standard.removeObject(forKey: "playerShuffleMode")
                UserDefaults.standard.removeObject(forKey: "playerRepeatMode")
            }
        }
    }

    /// Which buttons to show in the Now Playing widget: skip forward/backward or next/previous track.
    var mediaControlStyle: MediaControlStyle {
        didSet {
            UserDefaults.standard.set(self.mediaControlStyle.rawValue, forKey: Keys.mediaControlStyle)
        }
    }

    /// Preferred audio quality for playback through the YouTube Music WebView.
    var playbackAudioQuality: PlaybackAudioQuality {
        didSet {
            UserDefaults.standard.set(self.playbackAudioQuality.rawValue, forKey: Keys.playbackAudioQuality)
        }
    }

    /// Per-service enabled flags stored as a dictionary.
    private var enabledServices: [String: Bool] {
        didSet {
            UserDefaults.standard.set(self.enabledServices, forKey: Keys.enabledServices)
        }
    }

    /// Whether a specific scrobbling service is enabled by name.
    func isServiceEnabled(_ serviceName: String) -> Bool {
        self.enabledServices[serviceName] ?? false
    }

    /// Sets the enabled state for a specific scrobbling service by name.
    func setServiceEnabled(_ serviceName: String, _ enabled: Bool) {
        self.enabledServices[serviceName] = enabled
    }

    /// Whether Last.fm scrobbling is enabled (backward-compatible convenience).
    var lastFMEnabled: Bool {
        get { self.isServiceEnabled("Last.fm") }
        set { self.setServiceEnabled("Last.fm", newValue) }
    }

    /// Percentage of track duration required before scrobbling (0.0–1.0).
    var scrobblePercentThreshold: Double {
        didSet {
            UserDefaults.standard.set(self.scrobblePercentThreshold, forKey: Keys.scrobblePercentThreshold)
        }
    }

    /// Minimum seconds of play time before scrobbling (overrides percentage for long tracks).
    var scrobbleMinSeconds: TimeInterval {
        didSet {
            UserDefaults.standard.set(self.scrobbleMinSeconds, forKey: Keys.scrobbleMinSeconds)
        }
    }

    /// The YouTube Music tab last on screen, for Last Used. The main window writes it as the
    /// tab changes; Search is not a tab and is not kept.
    var lastUsedMusicTab: NavigationItem? {
        get { UserDefaults.standard.string(forKey: Keys.lastUsedMusicTab).flatMap(NavigationItem.tab(id:)) }
        set { UserDefaults.standard.set(newValue?.id, forKey: Keys.lastUsedMusicTab) }
    }

    /// The YouTube tab last on screen, for Last Used.
    var lastUsedYouTubeTab: YouTubeNavigationItem? {
        get { UserDefaults.standard.string(forKey: Keys.lastUsedYouTubeTab).flatMap(YouTubeNavigationItem.tab(id:)) }
        set { UserDefaults.standard.set(newValue?.id, forKey: Keys.lastUsedYouTubeTab) }
    }

    /// Whether synced lyrics are preferred.
    var syncedLyricsEnabled: Bool {
        didSet {
            UserDefaults.standard.set(self.syncedLyricsEnabled, forKey: Keys.syncedLyricsEnabled)
        }
    }

    /// Whether romanization of non-Latin lyrics is enabled.
    var romanizationEnabled: Bool {
        didSet {
            UserDefaults.standard.set(self.romanizationEnabled, forKey: Keys.romanizationEnabled)
        }
    }

    /// Whether the mini player floats above other windows.
    var keepMiniPlayerOnTop: Bool {
        didSet {
            UserDefaults.standard.set(self.keepMiniPlayerOnTop, forKey: Keys.keepMiniPlayerOnTop)
        }
    }

    /// Whether what's playing shows on the user's Discord profile, through the
    /// Discord app running on this Mac. Off by default.
    var discordRichPresenceEnabled: Bool = UserDefaults.standard.object(forKey: Keys.discordRichPresenceEnabled) as? Bool ?? false {
        didSet {
            UserDefaults.standard.set(self.discordRichPresenceEnabled, forKey: Keys.discordRichPresenceEnabled)
        }
    }

    /// Whether the regular YouTube video window floats above standard windows.
    var keepYouTubeVideoOnTop: Bool {
        didSet {
            UserDefaults.standard.set(self.keepYouTubeVideoOnTop, forKey: Keys.keepYouTubeVideoOnTop)
        }
    }

    // MARK: - Smart Shuffle defaults & ranges (single source of truth)

    /// Default cadence: insert a burst of suggestions every N originals.
    static let smartShuffleSuggestEveryNDefault = 3
    /// Valid range for the insert-every-N cadence.
    static let smartShuffleSuggestEveryNRange = 1 ... 6
    /// Default number of suggestions inserted at each slot.
    static let smartShuffleBurstDefault = 1
    /// Valid range for the per-insertion burst.
    static let smartShuffleBurstRange = 1 ... 5
    /// Default number of suggestions to keep queued ahead of the current track.
    static let smartShuffleSuggestionsAheadDefault = 20
    /// Valid range for how many suggestions to keep queued ahead.
    static let smartShuffleSuggestionsAheadRange = 5 ... 100

    private static func clamp(_ value: Int, to range: ClosedRange<Int>) -> Int {
        min(max(value, range.lowerBound), range.upperBound)
    }

    /// Whether Smart Shuffle (the third shuffle state) is available from the shuffle button.
    var smartShuffleEnabled: Bool {
        didSet {
            UserDefaults.standard.set(self.smartShuffleEnabled, forKey: Keys.smartShuffleEnabled)
        }
    }

    /// Smart Shuffle interleave cadence: insert a burst of suggestions every N songs (1...6).
    var smartShuffleSuggestEveryN: Int {
        didSet {
            let clamped = Self.clamp(self.smartShuffleSuggestEveryN, to: Self.smartShuffleSuggestEveryNRange)
            if clamped != self.smartShuffleSuggestEveryN {
                self.smartShuffleSuggestEveryN = clamped
            }
            UserDefaults.standard.set(clamped, forKey: Keys.smartShuffleSuggestEveryN)
        }
    }

    /// Smart Shuffle burst: how many suggestions to insert at each slot (1...5).
    var smartShuffleBurst: Int {
        didSet {
            let clamped = Self.clamp(self.smartShuffleBurst, to: Self.smartShuffleBurstRange)
            if clamped != self.smartShuffleBurst {
                self.smartShuffleBurst = clamped
            }
            UserDefaults.standard.set(clamped, forKey: Keys.smartShuffleBurst)
        }
    }

    /// Smart Shuffle: how many suggestions to keep queued ahead of the current track (5...100).
    var smartShuffleSuggestionsAhead: Int {
        didSet {
            let clamped = Self.clamp(self.smartShuffleSuggestionsAhead, to: Self.smartShuffleSuggestionsAheadRange)
            if clamped != self.smartShuffleSuggestionsAhead {
                self.smartShuffleSuggestionsAhead = clamped
            }
            UserDefaults.standard.set(clamped, forKey: Keys.smartShuffleSuggestionsAhead)
        }
    }

    /// Whether the ambient color backdrop is shown on the YouTube watch page.
    /// Applies to regular YouTube videos only, not the Music experience.
    var ambientBackdropEnabled: Bool {
        didSet {
            UserDefaults.standard.set(self.ambientBackdropEnabled, forKey: Keys.ambientBackdropEnabled)
        }
    }

    /// The chosen ambient backdrop style when the feature is enabled.
    var ambientBackdropStyle: AmbientBackdropStyle {
        didSet {
            UserDefaults.standard.set(self.ambientBackdropStyle.rawValue, forKey: Keys.ambientBackdropStyle)
        }
    }

    /// YouTube's pages in dark mode: the system's dark grey or pure black.
    var youtubeDarkTheme: YouTubeDarkTheme {
        didSet {
            UserDefaults.standard.set(self.youtubeDarkTheme.rawValue, forKey: Keys.youtubeDarkTheme)
        }
    }

    /// What a playing YouTube video does when the user leaves its watch page:
    /// shrink into the player bar, pop out to the floating window, or stop
    /// (ADR-0073). Applies to regular YouTube videos only, not the Music
    /// experience.
    var youtubeLeaveVideoBehavior: YouTubeLeaveVideoBehavior {
        didSet {
            UserDefaults.standard.set(self.youtubeLeaveVideoBehavior.rawValue, forKey: Keys.youtubeLeaveVideoBehavior)
        }
    }

    #if os(macOS)
        /// Whether the parts of a YouTube video that SponsorBlock's community marked are skipped
        /// (ADR-0083). On by default. The iPhone and iPad app has the same setting of its own
        /// (`SettingsManager+Mobile`).
        var sponsorBlockEnabled: Bool {
            didSet {
                UserDefaults.standard.set(self.sponsorBlockEnabled, forKey: Keys.sponsorBlockEnabled)
            }
        }

        /// The kinds of marked parts skipped while SponsorBlock is on.
        var sponsorBlockCategories: Set<SponsorBlockSegment.Category> {
            didSet {
                UserDefaults.standard.set(
                    self.sponsorBlockCategories.map(\.rawValue).sorted(),
                    forKey: Keys.sponsorBlockCategories
                )
            }
        }
    #endif

    /// Whether YouTube videos play in YouTube's embedded player instead of the
    /// full watch page: less memory and a faster start, with the watch page as
    /// the fallback for videos the embed refuses (ADR-0075). Off by default,
    /// experimental. Takes effect with the next video that loads.
    var youtubeLighterPlayerEnabled: Bool {
        didSet {
            UserDefaults.standard.set(self.youtubeLighterPlayerEnabled, forKey: Keys.youtubeLighterPlayer)
        }
    }

    /// Whether a trackpad swipe to the right goes back a page, like a browser.
    var swipeToGoBackEnabled: Bool {
        didSet {
            UserDefaults.standard.set(self.swipeToGoBackEnabled, forKey: Keys.swipeToGoBackEnabled)
        }
    }

    /// Which items the YouTube Music player bar shows, and where.
    var musicPlayerBar: PlayerBarConfiguration<MusicPlayerBarItem> {
        didSet {
            Self.save(self.musicPlayerBar, forKey: Keys.musicPlayerBar, to: UserDefaults.standard)
        }
    }

    /// Which items the YouTube player bar shows, and where.
    var youtubePlayerBar: PlayerBarConfiguration<YouTubePlayerBarItem> {
        didSet {
            Self.save(self.youtubePlayerBar, forKey: Keys.youtubePlayerBar, to: UserDefaults.standard)
        }
    }

    /// The lines of the YouTube player bar's details blocks.
    var youtubePlayerBarDetails: YouTubePlayerBarDetails {
        didSet {
            Self.saveJSON(self.youtubePlayerBarDetails, forKey: Keys.youtubePlayerBarDetails, to: UserDefaults.standard)
        }
    }

    /// Which tabs the toolbar shows in YouTube Music, and in what order.
    var musicTabs: TabBarLayout<NavigationItem> {
        didSet {
            Self.saveJSON(self.musicTabs, forKey: Keys.musicTabs, to: UserDefaults.standard)
        }
    }

    /// Which tabs the toolbar shows in YouTube, and in what order.
    var youtubeTabs: TabBarLayout<YouTubeNavigationItem> {
        didSet {
            Self.saveJSON(self.youtubeTabs, forKey: Keys.youtubeTabs, to: UserDefaults.standard)
        }
    }

    /// Which parts of the YouTube watch page show.
    var youtubeWatchPage: YouTubeWatchPageLayout {
        didSet {
            Self.saveJSON(self.youtubeWatchPage, forKey: Keys.youtubeWatchPage, to: UserDefaults.standard)
        }
    }

    /// How large YouTube's card grids draw their cards; 1 is the standard
    /// size. One of `YouTubeGridZoom.levels`.
    var youtubeGridZoom: Double {
        didSet {
            UserDefaults.standard.set(self.youtubeGridZoom, forKey: Keys.youtubeGridZoom)
        }
    }

    /// Whether the YouTube player controls overlay the docked watch-page video,
    /// auto-hiding like a regular video player, instead of sitting in the bar at
    /// the bottom of the window. Applies to regular YouTube videos only, not the
    /// Music experience.
    var showYouTubeControlsOnVideo: Bool {
        didSet {
            UserDefaults.standard.set(self.showYouTubeControlsOnVideo, forKey: Keys.showYouTubeControlsOnVideo)
        }
    }

    /// The style the YouTube watch page should request: the chosen style when
    /// enabled, `.off` when the feature is disabled. Runtime energy/accessibility
    /// downgrades are applied inside `AmbientVideoBackdrop`, which observes those
    /// external states directly.
    var resolvedAmbientStyle: AmbientBackdropStyle {
        Self.resolveAmbientStyle(
            enabled: self.ambientBackdropEnabled,
            preferredStyle: self.ambientBackdropStyle
        )
    }

    nonisolated static func resolveAmbientStyle(
        enabled: Bool,
        preferredStyle: AmbientBackdropStyle
    ) -> AmbientBackdropStyle {
        guard enabled, preferredStyle != .off else { return .off }
        return preferredStyle
    }

    /// The language used for the app interface and API content.
    var contentLanguage: ContentLanguage {
        didSet {
            UserDefaults.standard.set(self.contentLanguage.rawValue, forKey: Keys.contentLanguage)
            AppLocalization.setLanguage(self.contentLanguage.languageCode)
            APICache.shared.invalidateAll()
        }
    }

    #if DEBUG
        /// Debug-only switch that forces the app to render macOS 15 fallback UI on newer OS versions.
        var useLegacyMacOS15UI: Bool {
            didSet {
                UserDefaults.standard.set(self.useLegacyMacOS15UI, forKey: Keys.useLegacyMacOS15UI)
            }
        }
    #else
        /// Release builds always use the native UI for the host OS.
        let useLegacyMacOS15UI = false
    #endif

    // MARK: - Initialization

    static func loadKeepYouTubeVideoOnTop(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Keys.keepYouTubeVideoOnTop) as? Bool ?? false
    }

    /// The saved choice for leaving a playing video. Before it was a choice it
    /// was a toggle: on pops out, off stops. Never set, the video shrinks into
    /// the player bar.
    static func loadYouTubeLeaveVideoBehavior(from defaults: UserDefaults) -> YouTubeLeaveVideoBehavior {
        #if os(iOS)
            // The iPhone and iPad app has no such choice: a video left while it plays goes to
            // the mini player, which the shared player calls popping out.
            return .popOutToWindow
        #else
            return YouTubeLeaveVideoBehavior.load(
                stored: defaults.string(forKey: Keys.youtubeLeaveVideoBehavior),
                legacyPopOut: defaults.object(forKey: Keys.popOutVideoOnNavigateAway) as? Bool
            )
        #endif
    }

    static func loadYouTubeLighterPlayerEnabled(from defaults: UserDefaults) -> Bool {
        #if os(iOS)
            // Off on iPhone and iPad until they have been tried with it (ADR-0075).
            return false
        #else
            return defaults.object(forKey: Keys.youtubeLighterPlayer) as? Bool ?? false
        #endif
    }

    static func loadShowYouTubeControlsOnVideo(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Keys.showYouTubeControlsOnVideo) as? Bool ?? false
    }

    static func loadSwipeToGoBackEnabled(from defaults: UserDefaults) -> Bool {
        defaults.object(forKey: Keys.swipeToGoBackEnabled) as? Bool ?? true
    }

    /// A saved player bar layout, or the standard one when there is none or
    /// it can't be read. A layout saved with items in the window toolbar
    /// gets them back on the bar, and is saved that way.
    static func loadPlayerBar<Item>(
        forKey key: String,
        from defaults: UserDefaults,
        standard: PlayerBarConfiguration<Item>
    ) -> PlayerBarConfiguration<Item> {
        guard let data = defaults.data(forKey: key),
              let configuration = try? JSONDecoder().decode(PlayerBarConfiguration<Item>.self, from: data)
        else {
            return standard
        }
        if PlayerBarConfiguration<Item>.containsToolbar(data) {
            Self.save(configuration, forKey: key, to: defaults)
        }
        return configuration
    }

    /// The saved YouTube tabs; before there were any, a rearranged sidebar's
    /// order, or else the standard tabs.
    static func loadYouTubeTabs(from defaults: UserDefaults) -> TabBarLayout<YouTubeNavigationItem> {
        if let data = defaults.data(forKey: Keys.youtubeTabs),
           let layout = try? JSONDecoder().decode(TabBarLayout<YouTubeNavigationItem>.self, from: data)
        {
            return layout
        }
        if let data = defaults.data(forKey: Keys.youtubeSidebarOrder),
           let sidebarOrder = try? JSONDecoder().decode(YouTubeSidebarOrder.self, from: data)
        {
            return .migrating(sidebarOrder: sidebarOrder)
        }
        return .standard
    }

    static func save(_ configuration: PlayerBarConfiguration<some PlayerBarItemKind>, forKey key: String, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(configuration) else { return }
        defaults.set(data, forKey: key)
    }

    /// A JSON-stored setting, or `fallback` when it's missing or unreadable.
    static func loadJSON<Value: Decodable>(_: Value.Type, forKey key: String, from defaults: UserDefaults, fallback: Value) -> Value {
        guard let data = defaults.data(forKey: key), let value = try? JSONDecoder().decode(Value.self, from: data) else {
            return fallback
        }
        return value
    }

    static func saveJSON(_ value: some Encodable, forKey key: String, to defaults: UserDefaults) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        defaults.set(data, forKey: key)
    }

    static func loadAppearance(from defaults: UserDefaults) -> AppAppearance {
        defaults.string(forKey: Keys.appearance).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    /// Loads every setting. The iOS block takes the body past SwiftLint's limit; the Mac's part
    /// is as long as it was.
    private init() { // swiftlint:disable:this function_body_length
        // Load persisted settings or use defaults
        self.appearance = Self.loadAppearance(from: UserDefaults.standard)
        self.showNowPlayingNotifications = UserDefaults.standard.object(forKey: Keys.showNowPlayingNotifications) as? Bool ?? true
        self.hapticFeedbackEnabled = UserDefaults.standard.object(forKey: Keys.hapticFeedbackEnabled) as? Bool ?? true
        self.rememberPlaybackSettings = UserDefaults.standard.object(forKey: Keys.rememberPlaybackSettings) as? Bool ?? false

        // Load per-service enabled flags, migrating from legacy lastFMEnabled if needed
        if let stored = UserDefaults.standard.dictionary(forKey: Keys.enabledServices) as? [String: Bool] {
            self.enabledServices = stored
        } else if let legacyEnabled = UserDefaults.standard.object(forKey: Keys.lastFMEnabled) as? Bool {
            // Migrate from single-service flag to dictionary
            self.enabledServices = ["Last.fm": legacyEnabled]
        } else {
            self.enabledServices = [:]
        }
        self.scrobblePercentThreshold = UserDefaults.standard.object(forKey: Keys.scrobblePercentThreshold) as? Double ?? 0.5
        self.scrobbleMinSeconds = UserDefaults.standard.object(forKey: Keys.scrobbleMinSeconds) as? Double ?? 240
        self.syncedLyricsEnabled = UserDefaults.standard.object(forKey: Keys.syncedLyricsEnabled) as? Bool ?? true
        self.romanizationEnabled = UserDefaults.standard.object(forKey: Keys.romanizationEnabled) as? Bool ?? true
        #if os(iOS)
            // Read again the way every iPhone and iPad switch is read, so a launch argument
            // (text, which a cast to Bool doesn't take) can set it for a run on a device.
            self.romanizationEnabled = Self.isOn(Keys.romanizationEnabled, in: .standard, unlessStored: true)
            self.youtubeAutoplayEnabled = Self.isOn(Keys.youtubeAutoplayEnabled, in: .standard, unlessStored: false)
        #endif
        self.keepMiniPlayerOnTop = UserDefaults.standard.object(forKey: Keys.keepMiniPlayerOnTop) as? Bool ?? false
        self.keepYouTubeVideoOnTop = Self.loadKeepYouTubeVideoOnTop(from: UserDefaults.standard)
        self.smartShuffleEnabled = UserDefaults.standard.object(forKey: Keys.smartShuffleEnabled) as? Bool ?? true
        // Property observers do not fire for assignments in init, so clamp persisted values here too.
        self.smartShuffleSuggestEveryN = Self.clamp(
            UserDefaults.standard.object(forKey: Keys.smartShuffleSuggestEveryN) as? Int ?? Self.smartShuffleSuggestEveryNDefault,
            to: Self.smartShuffleSuggestEveryNRange
        )
        self.smartShuffleBurst = Self.clamp(
            UserDefaults.standard.object(forKey: Keys.smartShuffleBurst) as? Int ?? Self.smartShuffleBurstDefault,
            to: Self.smartShuffleBurstRange
        )
        self.smartShuffleSuggestionsAhead = Self.clamp(
            UserDefaults.standard.object(forKey: Keys.smartShuffleSuggestionsAhead) as? Int ?? Self.smartShuffleSuggestionsAheadDefault,
            to: Self.smartShuffleSuggestionsAheadRange
        )
        self.ambientBackdropEnabled = UserDefaults.standard.object(forKey: Keys.ambientBackdropEnabled) as? Bool ?? true
        self.youtubeDarkTheme = UserDefaults.standard.string(forKey: Keys.youtubeDarkTheme).flatMap(YouTubeDarkTheme.init(rawValue:)) ?? .standard
        self.youtubeLeaveVideoBehavior = Self.loadYouTubeLeaveVideoBehavior(from: UserDefaults.standard)
        #if os(macOS)
            self.sponsorBlockEnabled = UserDefaults.standard.object(forKey: Keys.sponsorBlockEnabled) as? Bool ?? true
            self.sponsorBlockCategories = UserDefaults.standard.stringArray(forKey: Keys.sponsorBlockCategories)
                .map { Set($0.compactMap(SponsorBlockSegment.Category.init(rawValue:))) }
                ?? SponsorBlockSegment.Category.skippedByDefault
        #endif
        self.youtubeLighterPlayerEnabled = Self.loadYouTubeLighterPlayerEnabled(from: UserDefaults.standard)
        self.showYouTubeControlsOnVideo = Self.loadShowYouTubeControlsOnVideo(from: UserDefaults.standard)
        self.swipeToGoBackEnabled = Self.loadSwipeToGoBackEnabled(from: UserDefaults.standard)
        let defaults = UserDefaults.standard
        self.musicPlayerBar = Self.loadPlayerBar(forKey: Keys.musicPlayerBar, from: defaults, standard: .standard)
        self.youtubePlayerBarDetails = Self.loadJSON(YouTubePlayerBarDetails.self, forKey: Keys.youtubePlayerBarDetails, from: defaults, fallback: .standard)
        self.youtubeWatchPage = Self.loadJSON(YouTubeWatchPageLayout.self, forKey: Keys.youtubeWatchPage, from: defaults, fallback: .standard)
        self.musicTabs = Self.loadJSON(TabBarLayout<NavigationItem>.self, forKey: Keys.musicTabs, from: defaults, fallback: .standard)
        self.youtubeTabs = Self.loadYouTubeTabs(from: defaults)
        self.youtubeGridZoom = YouTubeGridZoom.level(nearest: defaults.object(forKey: Keys.youtubeGridZoom) as? Double ?? YouTubeGridZoom.standard)
        self.youtubePlayerBar = Self.loadPlayerBar(
            forKey: Keys.youtubePlayerBar,
            from: UserDefaults.standard,
            standard: .standard
        )
        #if DEBUG
            self.useLegacyMacOS15UI = UserDefaults.standard.object(forKey: Keys.useLegacyMacOS15UI) as? Bool ?? false
        #endif

        if let rawValue = UserDefaults.standard.string(forKey: Keys.mediaControlStyle),
           let style = MediaControlStyle(rawValue: rawValue)
        {
            self.mediaControlStyle = style
        } else {
            self.mediaControlStyle = .nextPreviousTrack
        }

        if let rawValue = UserDefaults.standard.string(forKey: Keys.playbackAudioQuality),
           let quality = PlaybackAudioQuality(rawValue: rawValue)
        {
            self.playbackAudioQuality = quality
        } else {
            self.playbackAudioQuality = .auto
        }

        if let rawValue = UserDefaults.standard.string(forKey: Keys.ambientBackdropStyle),
           let style = AmbientBackdropStyle(rawValue: rawValue),
           style != .off
        {
            self.ambientBackdropStyle = style
        } else {
            self.ambientBackdropStyle = Self.defaultAmbientBackdropStyle
        }

        if let rawValue = UserDefaults.standard.string(forKey: Keys.defaultLaunchPage),
           let page = LaunchPage(rawValue: rawValue)
        {
            self.defaultLaunchPage = page
        } else {
            self.defaultLaunchPage = .home
        }

        let storedContentLanguage = UserDefaults.standard.string(forKey: Keys.contentLanguage)
        self.contentLanguage = ContentLanguage.stored(rawValue: storedContentLanguage)
        if storedContentLanguage == ContentLanguage.removedRussianRawValue {
            // Drop the removed Russian option. Other unknown values may come from
            // a newer build, so they stay for it to read.
            UserDefaults.standard.removeObject(forKey: Keys.contentLanguage)
        }

        if let rawValue = UserDefaults.standard.string(forKey: Keys.appSource),
           let source = AppSource(rawValue: rawValue)
        {
            self.appSource = SettingsManager.loadAppMode(from: .standard).forcedSource ?? source
        } else {
            self.appSource = SettingsManager.loadAppMode(from: .standard).forcedSource ?? .music
        }

        AppLocalization.setLanguage(self.contentLanguage.languageCode)

        // Persist migration from legacy lastFMEnabled key (must run after all properties initialized)
        if UserDefaults.standard.object(forKey: Keys.enabledServices) == nil,
           UserDefaults.standard.object(forKey: Keys.lastFMEnabled) != nil
        {
            UserDefaults.standard.set(self.enabledServices, forKey: Keys.enabledServices)
            UserDefaults.standard.removeObject(forKey: Keys.lastFMEnabled)
        }
    }

    // MARK: - Computed Properties

    /// The YouTube Music tab the app opens on: the one picked in Settings, or with Last Used
    /// the one last on screen.
    var launchNavigationItem: NavigationItem {
        if self.defaultLaunchPage == .lastUsed {
            return self.lastUsedMusicTab ?? .home
        }
        return self.defaultLaunchPage.navigationItem
    }

    /// The YouTube tab the app opens on: Home, or with Last Used the one last on screen.
    var launchYouTubeNavigationItem: YouTubeNavigationItem {
        self.defaultLaunchPage == .lastUsed ? self.lastUsedYouTubeTab ?? .home : .home
    }
}
