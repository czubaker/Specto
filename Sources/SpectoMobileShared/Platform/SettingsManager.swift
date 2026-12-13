import Foundation
import Observation
import SwiftUI

// MARK: - SettingsManager

/// The settings of the Apple Watch app.
///
/// The Mac app's `SettingsManager` (`Sources/Specto/Services/SettingsManager.swift`) holds its
/// windows, toolbar and player bars, and the iPhone and iPad app compiles it, with its own
/// settings beside it (`Sources/SpectoMobile/App/SettingsManager+Mobile.swift`). Shared code
/// the Watch compiles only asks for the content language, and the Watch app for the accent, so
/// the Watch keeps this smaller class under the same name and the same `UserDefaults` key.
@MainActor
@Observable
final class SettingsManager {
    static let shared = SettingsManager()

    enum Keys {
        static let contentLanguage = "settings.contentLanguage"
    }

    /// The language of the interface and of what YouTube sends.
    var contentLanguage: ContentLanguage {
        didSet {
            self.defaults.set(self.contentLanguage.rawValue, forKey: Keys.contentLanguage)
            AppLocalization.setLanguage(self.contentLanguage.languageCode)
        }
    }

    /// The accent of Specto's own controls. The Watch has no picker for it.
    var accentColor: Color = PackageResourceLookup.defaultBrandAccent

    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.contentLanguage = ContentLanguage.stored(rawValue: defaults.string(forKey: Keys.contentLanguage))
        AppLocalization.setLanguage(self.contentLanguage.languageCode)
    }
}
