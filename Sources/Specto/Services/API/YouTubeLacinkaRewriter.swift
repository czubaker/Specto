import Foundation

// MARK: - YouTubeLacinkaRewriter

/// Rewrites YouTube's own labels in a Belarusian response in Łacinka, for the
/// app's Łacinka language (ADR-0062). YouTube has no Łacinka, so the app asks
/// it for Belarusian (`hl=be`, ADR-0060) and this turns view counts, upload
/// dates, subscriber counts, badges, chips and shelf titles into Łacinka
/// before the parsers read them.
///
/// Titles, names, descriptions and comments are what people wrote and stay as
/// they are. Labels that YouTube mixes with names (a song's "Песня • Artist •
/// 1,2 млн прайграванняў") change only in the parts that are YouTube's own: a
/// count, or words from its label vocabulary, never a link. Text with letters
/// Belarusian doesn't have (Russian "и", "щ", "ъ"; Ukrainian "ї", "є") is
/// another language's and stays.
enum YouTubeLacinkaRewriter {
    /// Whether the app shows Łacinka, so responses need rewriting.
    static var isActive: Bool {
        AppLocalization.overrideLanguageCode == "be-Latn"
    }

    /// The response with YouTube's labels in Łacinka, when the app shows
    /// Łacinka; otherwise the response unchanged.
    static func rewriteIfActive(_ json: [String: Any]) -> [String: Any] {
        guard self.isActive else { return json }
        return self.rewrite(json)
    }

    /// The response with YouTube's labels in Łacinka.
    static func rewrite(_ json: [String: Any]) -> [String: Any] {
        self.rewrite(dictionary: json, parentKey: nil, mode: .content)
    }

    // MARK: - Keys

    private enum Mode {
        /// What people wrote: left alone.
        case content
        /// Wholly YouTube's: every string changes.
        case label
        /// YouTube's words around names: counts and label words change.
        case mixed
    }

    /// Keys whose whole (small) value is YouTube's label text.
    private static let labelKeys: Set<String> = [
        "viewCountText", "shortViewCountText", "publishedTimeText", "subscriberCountText",
        "videoCountText", "videoCountShortText", "voteCount", "lengthText", "dateText",
        "relativeDateText", "viewCount", "shortViewCount", "originalViewCount", "publishedTime",
        "likeCountNotliked", "likeCountLiked", "replyCount", "sentTimeText", "monthlyListenerCount",
        "badgeText", "subscriberCount",
    ]

    /// Keys that are YouTube's label text only inside one renderer: a shelf's
    /// title is YouTube's, a video's title isn't.
    private static let labelKeysByParent: [String: Set<String>] = [
        "chipCloudChipRenderer": ["text"],
        "chipViewModel": ["text"],
        "tabRenderer": ["title"],
        "expandableTabRenderer": ["title"],
        "musicNavigationButtonRenderer": ["buttonText"],
        "textBadgeRenderer": ["text"],
        "metadataBadgeRenderer": ["label"],
        "searchFilterRenderer": ["label"],
        "searchFilterGroupRenderer": ["title"],
        "shelfRenderer": ["title"],
        "richShelfRenderer": ["title"],
        "reelShelfRenderer": ["title"],
        "musicShelfRenderer": ["title"],
        "musicCarouselShelfBasicHeaderRenderer": ["title", "strapline"],
        "overlayMetadata": ["secondaryText"],
        "thumbnailOverlayTimeStatusRenderer": ["text"],
    ]

    /// Keys whose value mixes YouTube's words with names.
    private static let mixedKeys: Set<String> = [
        "subtitle", "secondSubtitle", "flexColumns", "metadataRows", "straplineTextTwo",
    ]

    /// Words YouTube uses around names in Belarusian labels, lowercased.
    static let labelVocabulary: Set<String> = [
        // Item kinds
        "песня", "песні", "відэа", "альбом", "альбомы", "сінгл", "сінглы", "ep", "плэй-ліст",
        "плэй-лісты", "выканаўца", "выканаўцы", "эпізод", "эпізоды", "падкаст", "падкасты",
        "профіль", "канал", "каналы", "кампазіцыя", "кампазіцыі", "кампазіцый", "мікс", "і", "серыя",
        "трэк", "міні-альбом", "хіт-парад", "аўдыякніга",
        // Counts
        "тыс", "млн", "млрд", "прагляд", "прагляды", "праглядаў", "прайграванне", "прайграванні",
        "прайграванняў", "слухач", "слухачы", "слухачоў", "падпісчык", "падпісчыкі", "падпісчыкаў",
        "гледачоў", "глядзяць", "за", "месяц",
        // Times
        "таму", "секунду", "секунды", "секунд", "хвіліну", "хвіліны", "хвілін", "хвіліна",
        "гадзіну", "гадзіны", "гадзін", "гадзіна", "дзень", "дні", "дзён", "тыдзень", "тыдні",
        "тыдняў", "месяцы", "месяцаў", "год", "гады", "гадоў", "г", "учора", "сёння",
        // Live and badges
        "трансляцыя", "была", "ідзе", "прамы", "эфір", "запланавана", "прэм'ера", "новае", "новы",
        "субцітры", "апублікавана", "абноўлена",
    ]

    /// Cyrillic letters Belarusian doesn't use: Russian and Ukrainian ones.
    private static let foreignLetters = Set("иИщЩъЪїЇєЄ")

    // MARK: - Rewriting

    private static func mode(forKey key: String, parentKey: String?, inherited: Mode) -> Mode {
        guard inherited == .content else { return inherited }
        if self.labelKeys.contains(key) {
            return .label
        }
        if let parentKey, self.labelKeysByParent[parentKey]?.contains(key) == true {
            return .label
        }
        if self.mixedKeys.contains(key) {
            return .mixed
        }
        return .content
    }

    private static func rewrite(dictionary: [String: Any], parentKey: String?, mode: Mode) -> [String: Any] {
        var result = dictionary
        for (key, value) in dictionary {
            let childMode = self.mode(forKey: key, parentKey: parentKey, inherited: mode)
            if let rewritten = self.rewrite(value: value, key: key, mode: childMode) {
                result[key] = rewritten
            }
        }
        return result
    }

    /// The rewritten value, or nil when it stays as it is.
    private static func rewrite(value: Any, key: String, mode: Mode) -> Any? {
        switch value {
        case let string as String:
            return self.rewrite(string: string, mode: mode)
        case let dictionary as [String: Any]:
            // A link in mixed text is a name: an artist, an album, a channel.
            if mode == .mixed, dictionary["navigationEndpoint"] != nil {
                return nil
            }
            return self.rewrite(dictionary: dictionary, parentKey: key, mode: mode)
        case let array as [Any]:
            return array.map { element in
                self.rewrite(value: element, key: key, mode: mode) ?? element
            }
        default:
            return nil
        }
    }

    private static func rewrite(string: String, mode: Mode) -> String? {
        guard mode != .content,
              BelarusianLacinka.containsCyrillic(string),
              !string.contains(where: self.foreignLetters.contains)
        else { return nil }
        guard mode == .mixed else {
            return BelarusianLacinka.transliterate(string)
        }
        // "@handle • 335 тыс. падпісчыкаў": each part on its own.
        let parts = string.split(separator: "•", omittingEmptySubsequences: false).map { part in
            self.isLabelPart(String(part)) ? BelarusianLacinka.transliterate(String(part)) : String(part)
        }
        let rewritten = parts.joined(separator: "•")
        return rewritten == string ? nil : rewritten
    }

    /// Whether a part of mixed text is YouTube's: it starts with a count, or
    /// every word in it is a label word.
    static func isLabelPart(_ text: String) -> Bool {
        // YouTube wraps parts in direction marks.
        let marks = CharacterSet(charactersIn: "\u{200E}\u{200F}\u{2066}\u{2067}\u{2068}\u{2069}")
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines.union(marks))
        if trimmed.first?.isNumber == true {
            return true
        }
        let words = trimmed.lowercased()
            .split { !($0.isLetter || $0 == "'" || $0 == "’" || $0 == "-") }
            .filter { $0.contains(where: \.isLetter) }
        return !words.isEmpty && words.allSatisfy { self.labelVocabulary.contains(String($0)) }
    }
}
