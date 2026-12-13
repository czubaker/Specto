import Foundation
import Observation
import SwiftUI

// MARK: - SettingsManager

/// The settings of the iPhone, iPad and Apple Watch apps.
///
/// The Mac app's `SettingsManager` (`Sources/Specto/Services/SettingsManager.swift`) mostly holds
/// its windows, toolbar and player bars. Shared code only asks either one for the content language
/// and the accent color, so the mobile apps keep this smaller class under the same name and the
/// same `UserDefaults` keys.
@MainActor
@Observable
final class SettingsManager {
    static let shared = SettingsManager()

    enum Keys {
        static let contentLanguage = "settings.contentLanguage"
        static let accentColorHex = "settings.accentColorHex"
        static let romanizationEnabled = "settings.romanizationEnabled"
        static let youtubeAutoplayEnabled = "settings.youtube.autoplay.enabled"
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
    }

    /// The language of the interface and of what YouTube sends.
    var contentLanguage: ContentLanguage {
        didSet {
            self.defaults.set(self.contentLanguage.rawValue, forKey: Keys.contentLanguage)
            AppLocalization.setLanguage(self.contentLanguage.languageCode)
        }
    }

    /// Whether lyrics in other scripts also show a Latin transliteration.
    var romanizationEnabled: Bool {
        didSet {
            self.defaults.set(self.romanizationEnabled, forKey: Keys.romanizationEnabled)
        }
    }

    /// Whether the next video starts by itself when one ends.
    var youtubeAutoplayEnabled: Bool {
        didSet {
            self.defaults.set(self.youtubeAutoplayEnabled, forKey: Keys.youtubeAutoplayEnabled)
        }
    }

    /// Whether videos play in Specto's own player (the system's, with Picture in Picture and
    /// sound on the lock screen) rather than in YouTube's web player. Videos YouTube only gives
    /// to its own page play in the web player either way.
    var usesOwnPlayer: Bool {
        didSet {
            self.defaults.set(self.usesOwnPlayer, forKey: Keys.usesOwnPlayer)
        }
    }

    /// Whether leaving the app with a video playing moves it into Picture in Picture.
    var automaticPictureInPicture: Bool {
        didSet {
            self.defaults.set(self.automaticPictureInPicture, forKey: Keys.automaticPictureInPicture)
        }
    }

    /// Whether the parts of a video that SponsorBlock's community marked are skipped.
    var sponsorBlockEnabled: Bool {
        didSet {
            self.defaults.set(self.sponsorBlockEnabled, forKey: Keys.sponsorBlockEnabled)
        }
    }

    /// The kinds of marked parts that are skipped.
    var sponsorBlockCategories: Set<SponsorBlockSegment.Category> {
        didSet {
            self.defaults.set(self.sponsorBlockCategories.map(\.rawValue).sorted(), forKey: Keys.sponsorBlockCategories)
        }
    }

    /// Whether a song picked from a list comes up on its page. Otherwise it starts in the mini
    /// player, and the list stays on screen.
    var musicOpensPlayer: Bool {
        didSet {
            self.defaults.set(self.musicOpensPlayer, forKey: Keys.musicOpensPlayer)
        }
    }

    /// Whether the parts of a song's video that have no music in them are skipped. Songs have
    /// this setting of their own; what is skipped in a video is `sponsorBlockCategories`.
    var musicSkipsNonMusicParts: Bool {
        didSet {
            self.defaults.set(self.musicSkipsNonMusicParts, forKey: Keys.musicSkipsNonMusicParts)
        }
    }

    /// Whether the app is showing YouTube Music rather than YouTube.
    var showsMusic: Bool {
        didSet {
            self.defaults.set(self.showsMusic, forKey: Keys.showsMusic)
        }
    }

    /// What the tab bar's two places between Home and Search hold, by `DockItem` name. The
    /// account button leads to You, so by default neither place repeats it.
    var dockItemNames: [String] {
        didSet {
            self.defaults.set(self.dockItemNames, forKey: Keys.dockItems)
        }
    }

    static let defaultDockItemNames = ["subscriptions", "watchLater"]

    /// Whether feeds leave out the videos only a channel's paying members can watch.
    var hidesMembersOnlyVideos: Bool {
        didSet {
            self.defaults.set(self.hidesMembersOnlyVideos, forKey: Keys.hidesMembersOnlyVideos)
        }
    }

    /// The parts of Home from top to bottom, by `HomePart` name. Always all of them: a part
    /// that is not shown keeps its place (`hiddenHomePartNames`).
    var homePartNames: [String] {
        didSet {
            self.defaults.set(self.homePartNames, forKey: Keys.homeParts)
        }
    }

    /// The parts of Home that are not shown.
    var hiddenHomePartNames: [String] {
        didSet {
            self.defaults.set(self.hiddenHomePartNames, forKey: Keys.hiddenHomeParts)
        }
    }

    /// Whether Home offers YouTube's categories as a row of buttons, each showing its videos
    /// when tapped, rather than as a row of videos for each.
    var homeCategoriesAsButtons: Bool {
        didSet {
            self.defaults.set(self.homeCategoriesAsButtons, forKey: Keys.homeCategoriesAsButtons)
        }
    }

    static let defaultHomePartNames = ["categories", "continueWatching", "recommendations"]

    /// What a playing video does when the user leaves its page. The Mac asks (Settings → YouTube);
    /// the iPhone and iPad app moves it into the mini player, always, which the shared player calls
    /// popping out.
    let youtubeLeaveVideoBehavior: YouTubeLeaveVideoBehavior = .popOutToWindow

    /// The Mac's Lighter Video Player, YouTube's embed page in place of the watch page (ADR-0075).
    /// Off here until the iPhone and iPad have been tried with it.
    let youtubeLighterPlayerEnabled = false

    /// The accent of Specto's own controls. The mobile apps have no picker for it yet.
    var accentColor: Color = PackageResourceLookup.defaultBrandAccent

    /// What SponsorBlock skips until the viewer chooses: paid reads, the channel's own plugs,
    /// and "like and subscribe" reminders.
    static let defaultSponsorBlockCategories: Set<SponsorBlockSegment.Category> = [.sponsor, .selfPromotion, .interaction]

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.contentLanguage = ContentLanguage.stored(rawValue: defaults.string(forKey: Keys.contentLanguage))
        self.romanizationEnabled = Self.isOn(Keys.romanizationEnabled, in: defaults, unlessStored: true)
        self.youtubeAutoplayEnabled = Self.isOn(Keys.youtubeAutoplayEnabled, in: defaults, unlessStored: false)
        self.usesOwnPlayer = Self.isOn(Keys.usesOwnPlayer, in: defaults, unlessStored: true)
        self.automaticPictureInPicture = Self.isOn(Keys.automaticPictureInPicture, in: defaults, unlessStored: true)
        self.sponsorBlockEnabled = Self.isOn(Keys.sponsorBlockEnabled, in: defaults, unlessStored: true)
        let storedCategories = (defaults.stringArray(forKey: Keys.sponsorBlockCategories))?
            .compactMap(SponsorBlockSegment.Category.init(rawValue:))
        self.sponsorBlockCategories = storedCategories.map(Set.init) ?? Self.defaultSponsorBlockCategories
        self.musicOpensPlayer = defaults.bool(forKey: Keys.musicOpensPlayer)
        self.musicSkipsNonMusicParts = Self.isOn(Keys.musicSkipsNonMusicParts, in: defaults, unlessStored: true)
        self.showsMusic = defaults.bool(forKey: Keys.showsMusic)
        let storedDockItems = defaults.stringArray(forKey: Keys.dockItems) ?? []
        self.dockItemNames = storedDockItems.count == 2 ? storedDockItems : Self.defaultDockItemNames
        self.hidesMembersOnlyVideos = Self.isOn(Keys.hidesMembersOnlyVideos, in: defaults, unlessStored: true)
        self.homePartNames = defaults.stringArray(forKey: Keys.homeParts) ?? Self.defaultHomePartNames
        self.hiddenHomePartNames = defaults.stringArray(forKey: Keys.hiddenHomeParts) ?? []
        self.homeCategoriesAsButtons = Self.isOn(Keys.homeCategoriesAsButtons, in: defaults, unlessStored: true)
        AppLocalization.setLanguage(self.contentLanguage.languageCode)
    }

    /// A switch as it was stored, and `fallback` for one that never was.
    ///
    /// Not by casting what is stored to `Bool`: a launch argument (`-settings.… NO`, for a test
    /// run) is text, which `bool(forKey:)` reads and a cast does not.
    private static func isOn(_ key: String, in defaults: UserDefaults, unlessStored fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }
}

extension PackageResourceLookup {
    /// The accent Specto's own controls use. Read it in a view's body so a change re-tints it.
    @MainActor static var brandAccent: Color {
        SettingsManager.shared.accentColor
    }
}
