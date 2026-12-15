import Foundation

// MARK: - Content Language

extension SettingsManager {
    /// The languages of the Content Language setting. One choice sets both Specto's own
    /// language and the language YouTube and YouTube Music answer in (`hl`).
    enum ContentLanguage: String, CaseIterable, Identifiable {
        case system
        case arabic
        case belarusian
        case belarusianLatin
        case czech
        case german
        case english
        case spanish
        case french
        case indonesian
        case italian
        case japanese
        case korean
        case dutch
        case polish
        case portuguese
        case swedish
        case turkish
        case ukrainian
        case simplifiedChinese
        case traditionalChinese

        var id: String {
            rawValue
        }

        var displayName: String {
            switch self {
            case .system: String(localized: "System Default")
            case .arabic: "العربية"
            case .belarusian: "Беларуская"
            case .belarusianLatin: "Biełaruskaja (łacinka)"
            case .czech: "Čeština"
            case .dutch: "Nederlands"
            case .english: "English"
            case .french: "Français"
            case .german: "Deutsch"
            case .indonesian: "Bahasa Indonesia"
            case .italian: "Italiano"
            case .japanese: "日本語"
            case .korean: "한국어"
            case .polish: "Polski"
            case .portuguese: "Português"
            case .spanish: "Español"
            case .simplifiedChinese: "简体中文"
            case .swedish: "Svenska"
            case .traditionalChinese: "繁體中文"
            case .turkish: "Türkçe"
            case .ukrainian: "Українська"
            }
        }

        /// The language code for bundle lookup, or `nil` for the system default.
        var languageCode: String? {
            switch self {
            case .system: nil
            case .arabic: "ar"
            case .belarusian: "be"
            // Łacinka is Belarusian in the Latin script, named by script like
            // Chinese. Apple and CLDR use the same identifier.
            case .belarusianLatin: "be-Latn"
            case .czech: "cs"
            case .dutch: "nl"
            case .english: "en"
            case .french: "fr"
            case .german: "de"
            case .indonesian: "id"
            case .italian: "it"
            case .japanese: "ja"
            case .korean: "ko"
            case .polish: "pl"
            case .portuguese: "pt"
            case .spanish: "es"
            // Chinese is distinguished by script, not region, matching Apple's
            // localization identifiers. Verified against the InnerTube API: these
            // same codes are valid `hl` values and return correctly-scripted
            // responses, so no separate API mapping is needed.
            case .simplifiedChinese: "zh-Hans"
            case .swedish: "sv"
            case .traditionalChinese: "zh-Hant"
            case .turkish: "tr"
            case .ukrainian: "uk"
            }
        }

        /// The language code for YouTube Music API requests (`hl` parameter).
        /// Returns the explicit language code or derives one from the system locale,
        /// falling back to `"en"`.
        var apiLanguageCode: String {
            self.apiLanguageCode(for: Locale.current)
        }

        /// Resolves the API language code against an injectable system locale
        /// and preferred-language list.
        func apiLanguageCode(
            for systemLocale: Locale,
            preferredLanguages: [String] = Locale.preferredLanguages
        ) -> String {
            // YouTube and YouTube Music have no Łacinka: both reject
            // `hl=be-Latn` with HTTP 400, so content comes in Belarusian.
            if self == .belarusianLatin {
                return "be"
            }

            if let languageCode = self.languageCode {
                return languageCode
            }

            guard let systemCode = Self.systemAPILanguageCode(for: systemLocale) else {
                return "en"
            }
            guard systemCode == Self.excludedLanguageCode else {
                return systemCode
            }

            // Specto offers no Russian, so System Default never asks YouTube for
            // it either: like the UI, it takes the next preferred language that
            // Specto ships.
            let shipped = Self.shippedAPILanguageCodes
            return preferredLanguages.lazy
                .compactMap { Self.systemAPILanguageCode(for: Locale(identifier: $0)) }
                .first { shipped.contains($0) } ?? "en"
        }

        /// The language Specto never offers, in the UI or in requests to YouTube.
        private static let excludedLanguageCode = "ru"

        /// The saved value of the Russian option, which Specto removed.
        static let removedRussianRawValue = "russian"

        /// The `hl` values of the languages Specto ships (Łacinka sends `be`).
        private static var shippedAPILanguageCodes: Set<String> {
            Set(allCases.filter { $0 != .system }.map(\.apiLanguageCode))
        }

        /// The `hl` value for a system locale, or `nil` when it names no language.
        private static func systemAPILanguageCode(for locale: Locale) -> String? {
            let language = locale.language
            guard let languageCode = language.languageCode?.identifier else {
                return nil
            }

            return switch (languageCode, language.script?.identifier) {
            case ("zh", "Hans"): "zh-Hans"
            case ("zh", "Hant"): "zh-Hant"
            default: languageCode
            }
        }

        /// Reads a saved selection. Values from older builds that no longer
        /// exist, such as the removed Russian option, fall back to System Default.
        static func stored(rawValue: String?) -> ContentLanguage {
            rawValue.flatMap(ContentLanguage.init(rawValue:)) ?? .system
        }

        /// The locale matching this language selection.
        var locale: Locale {
            if let code = self.languageCode {
                Locale(identifier: code)
            } else {
                Self.systemLocale(Locale.current, preferredLanguages: Locale.preferredLanguages)
            }
        }

        /// The system locale, unless its language is Russian: then the language
        /// System Default sends to YouTube, keeping the system region, so dates and
        /// numbers aren't formatted in Russian either.
        static func systemLocale(_ current: Locale, preferredLanguages: [String]) -> Locale {
            guard current.language.languageCode?.identifier == self.excludedLanguageCode else {
                return current
            }

            let code = ContentLanguage.system.apiLanguageCode(for: current, preferredLanguages: preferredLanguages)
            var components = Locale.Components(identifier: code)
            components.region = current.region
            return Locale(components: components)
        }
    }
}
