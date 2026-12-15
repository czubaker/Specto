import Foundation
import Observation
import SwiftUI

// MARK: - SettingsManager + Mobile

/// The settings only the iPhone and iPad app has.
///
/// The app compiles the Mac's `SettingsManager` (`Sources/Specto/Services/SettingsManager.swift`),
/// so the Mac's views read and change their settings the Mac's way. What the Mac has no setting
/// for lives in `MobileSettings`, and these properties hand it on under the names every screen
/// already uses (`settings.usesOwnPlayer`, `$settings.showsMusic`). The Watch keeps a smaller
/// class of the same name (`Sources/SpectoMobileShared/Platform/SettingsManager.swift`).
extension SettingsManager {
    /// Whether videos play in Specto's own player (the system's, with Picture in Picture and
    /// sound on the lock screen) rather than in YouTube's web player. Videos YouTube only gives
    /// to its own page play in the web player either way.
    var usesOwnPlayer: Bool {
        get { MobileSettings.shared.usesOwnPlayer }
        set { MobileSettings.shared.usesOwnPlayer = newValue }
    }

    /// Whether leaving the app with a video playing moves it into Picture in Picture.
    var automaticPictureInPicture: Bool {
        get { MobileSettings.shared.automaticPictureInPicture }
        set { MobileSettings.shared.automaticPictureInPicture = newValue }
    }

    /// Whether the parts of a video that SponsorBlock's community marked are skipped.
    var sponsorBlockEnabled: Bool {
        get { MobileSettings.shared.sponsorBlockEnabled }
        set { MobileSettings.shared.sponsorBlockEnabled = newValue }
    }

    /// The kinds of marked parts that are skipped.
    var sponsorBlockCategories: Set<SponsorBlockSegment.Category> {
        get { MobileSettings.shared.sponsorBlockCategories }
        set { MobileSettings.shared.sponsorBlockCategories = newValue }
    }

    /// Whether a song picked from a list comes up on its page. Otherwise it starts in the mini
    /// player, and the list stays on screen.
    var musicOpensPlayer: Bool {
        get { MobileSettings.shared.musicOpensPlayer }
        set { MobileSettings.shared.musicOpensPlayer = newValue }
    }

    /// Whether the parts of a song's video that have no music in them are skipped. Songs have
    /// this setting of their own; what is skipped in a video is `sponsorBlockCategories`.
    var musicSkipsNonMusicParts: Bool {
        get { MobileSettings.shared.musicSkipsNonMusicParts }
        set { MobileSettings.shared.musicSkipsNonMusicParts = newValue }
    }

    /// Whether the app is showing YouTube Music rather than YouTube.
    var showsMusic: Bool {
        get { MobileSettings.shared.showsMusic }
        set { MobileSettings.shared.showsMusic = newValue }
    }

    /// What the tab bar's two places between Home and Search hold, by `DockItem` name. The
    /// account button leads to You, so by default neither place repeats it.
    var dockItemNames: [String] {
        get { MobileSettings.shared.dockItemNames }
        set { MobileSettings.shared.dockItemNames = newValue }
    }

    static var defaultDockItemNames: [String] {
        MobileSettings.defaultDockItemNames
    }

    /// Whether feeds leave out the videos only a channel's paying members can watch.
    var hidesMembersOnlyVideos: Bool {
        get { MobileSettings.shared.hidesMembersOnlyVideos }
        set { MobileSettings.shared.hidesMembersOnlyVideos = newValue }
    }

    /// The parts of Home from top to bottom, by `HomePart` name. Always all of them: a part
    /// that is not shown keeps its place (`hiddenHomePartNames`).
    var homePartNames: [String] {
        get { MobileSettings.shared.homePartNames }
        set { MobileSettings.shared.homePartNames = newValue }
    }

    /// The parts of Home that are not shown.
    var hiddenHomePartNames: [String] {
        get { MobileSettings.shared.hiddenHomePartNames }
        set { MobileSettings.shared.hiddenHomePartNames = newValue }
    }

    /// Whether Home offers YouTube's categories as a row of buttons, each showing its videos
    /// when tapped, rather than as a row of videos for each.
    var homeCategoriesAsButtons: Bool {
        get { MobileSettings.shared.homeCategoriesAsButtons }
        set { MobileSettings.shared.homeCategoriesAsButtons = newValue }
    }

    static var defaultHomePartNames: [String] {
        MobileSettings.defaultHomePartNames
    }

    /// What SponsorBlock skips until the viewer chooses.
    static var defaultSponsorBlockCategories: Set<SponsorBlockSegment.Category> {
        MobileSettings.defaultSponsorBlockCategories
    }

    /// A switch as it was stored, and `fallback` for one that never was.
    ///
    /// Not by casting what is stored to `Bool`: a launch argument (`-settings.… NO`, for a run
    /// on a device that nothing can tap) is text, which `bool(forKey:)` reads and a cast does
    /// not. The Mac's own switches that the iPhone reads are read this way too, in
    /// `SettingsManager.init`.
    nonisolated static func isOn(_ key: String, in defaults: UserDefaults, unlessStored fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }

    /// Share came to the iPad's standard player bar after its bar could be customized, and a
    /// saved bar doesn't take new standard items: one saved without it gets it once, where the
    /// standard bar has it (placed as items from the Mac's old toolbar are). Taken off the bar
    /// again, it stays off.
    func addShareToSavedPlayerBarOnce(in defaults: UserDefaults = .standard) {
        guard !defaults.bool(forKey: MobileSettings.Keys.playerBarShareAdded) else { return }
        defaults.set(true, forKey: MobileSettings.Keys.playerBarShareAdded)
        guard !self.youtubePlayerBar.contains(.share) else { return }
        self.youtubePlayerBar.restoreItemsFromToolbar([.share])
    }
}

// MARK: - MobileSettings

/// Where the iPhone and iPad app's own settings are kept, each under its `UserDefaults` key.
/// Read them through `SettingsManager`.
@MainActor
@Observable
final class MobileSettings {
    static let shared = MobileSettings()

    enum Keys {
        static let usesOwnPlayer = "settings.mobile.ownPlayer.enabled"
        static let automaticPictureInPicture = "settings.mobile.pictureInPicture.automatic"
        static let sponsorBlockEnabled = "settings.mobile.sponsorBlock.enabled"
        static let sponsorBlockCategories = "settings.mobile.sponsorBlock.categories"
        static let showsMusic = "settings.mobile.showsMusic"
        static let dockItems = "settings.mobile.dockItems"
        static let musicOpensPlayer = "settings.mobile.music.opensPlayer"
        static let musicSkipsNonMusicParts = "settings.mobile.music.skipsNonMusicParts"
        static let hidesMembersOnlyVideos = "settings.mobile.youtube.hidesMembersOnlyVideos"
        static let homeParts = "settings.mobile.youtube.home.parts"
        static let hiddenHomeParts = "settings.mobile.youtube.home.hiddenParts"
        static let homeCategoriesAsButtons = "settings.mobile.youtube.home.categoriesAsButtons"
        /// Share was put on a player bar saved without it (`addShareToSavedPlayerBarOnce`).
        static let playerBarShareAdded = "settings.mobile.playerBar.youtube.shareAdded"
    }

    static let defaultDockItemNames = ["subscriptions", "watchLater"]
    /// Continue Watching, the categories, the recommendations (`HomePart.standardOrder`). Until
    /// 1.10.0 the categories came first. Only an order somebody chose is stored (nothing is
    /// written until Settings changes it), so a device that never stored one takes the new
    /// order, and a stored one stays as it is.
    static let defaultHomePartNames = HomePart.standardOrder.map(\.rawValue)

    /// Paid reads, the channel's own plugs, and "like and subscribe" reminders.
    static let defaultSponsorBlockCategories: Set<SponsorBlockSegment.Category> = [.sponsor, .selfPromotion, .interaction]

    var usesOwnPlayer: Bool {
        didSet { self.defaults.set(self.usesOwnPlayer, forKey: Keys.usesOwnPlayer) }
    }

    var automaticPictureInPicture: Bool {
        didSet { self.defaults.set(self.automaticPictureInPicture, forKey: Keys.automaticPictureInPicture) }
    }

    var sponsorBlockEnabled: Bool {
        didSet { self.defaults.set(self.sponsorBlockEnabled, forKey: Keys.sponsorBlockEnabled) }
    }

    var sponsorBlockCategories: Set<SponsorBlockSegment.Category> {
        didSet {
            self.defaults.set(self.sponsorBlockCategories.map(\.rawValue).sorted(), forKey: Keys.sponsorBlockCategories)
        }
    }

    var musicOpensPlayer: Bool {
        didSet { self.defaults.set(self.musicOpensPlayer, forKey: Keys.musicOpensPlayer) }
    }

    var musicSkipsNonMusicParts: Bool {
        didSet { self.defaults.set(self.musicSkipsNonMusicParts, forKey: Keys.musicSkipsNonMusicParts) }
    }

    var showsMusic: Bool {
        didSet { self.defaults.set(self.showsMusic, forKey: Keys.showsMusic) }
    }

    var dockItemNames: [String] {
        didSet { self.defaults.set(self.dockItemNames, forKey: Keys.dockItems) }
    }

    var hidesMembersOnlyVideos: Bool {
        didSet { self.defaults.set(self.hidesMembersOnlyVideos, forKey: Keys.hidesMembersOnlyVideos) }
    }

    var homePartNames: [String] {
        didSet { self.defaults.set(self.homePartNames, forKey: Keys.homeParts) }
    }

    var hiddenHomePartNames: [String] {
        didSet { self.defaults.set(self.hiddenHomePartNames, forKey: Keys.hiddenHomeParts) }
    }

    var homeCategoriesAsButtons: Bool {
        didSet { self.defaults.set(self.homeCategoriesAsButtons, forKey: Keys.homeCategoriesAsButtons) }
    }

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let isOn = { (key: String, fallback: Bool) in
            SettingsManager.isOn(key, in: defaults, unlessStored: fallback)
        }
        self.usesOwnPlayer = isOn(Keys.usesOwnPlayer, true)
        self.automaticPictureInPicture = isOn(Keys.automaticPictureInPicture, true)
        self.sponsorBlockEnabled = isOn(Keys.sponsorBlockEnabled, true)
        let storedCategories = (defaults.stringArray(forKey: Keys.sponsorBlockCategories))?
            .compactMap(SponsorBlockSegment.Category.init(rawValue:))
        self.sponsorBlockCategories = storedCategories.map(Set.init) ?? Self.defaultSponsorBlockCategories
        self.musicOpensPlayer = defaults.bool(forKey: Keys.musicOpensPlayer)
        self.musicSkipsNonMusicParts = isOn(Keys.musicSkipsNonMusicParts, true)
        self.showsMusic = defaults.bool(forKey: Keys.showsMusic)
        let storedDockItems = defaults.stringArray(forKey: Keys.dockItems) ?? []
        self.dockItemNames = storedDockItems.count == 2 ? storedDockItems : Self.defaultDockItemNames
        self.hidesMembersOnlyVideos = isOn(Keys.hidesMembersOnlyVideos, true)
        self.homePartNames = defaults.stringArray(forKey: Keys.homeParts) ?? Self.defaultHomePartNames
        self.hiddenHomePartNames = defaults.stringArray(forKey: Keys.hiddenHomeParts) ?? []
        self.homeCategoriesAsButtons = isOn(Keys.homeCategoriesAsButtons, true)
    }
}

// MARK: - PackageResourceLookup + Accent

extension PackageResourceLookup {
    /// The accent Specto's own controls use. Read it in a view's body so a change re-tints it.
    @MainActor static var brandAccent: Color {
        SettingsManager.shared.accentColor
    }
}
