import Foundation

// MARK: - BelarusianLacinka

/// Writes Belarusian Cyrillic in Łacinka, the Belarusian Latin alphabet, with
/// the rules of `Scripts/belarusian-lacinka.py` (ADR-0060), which generates the
/// app's own `be-Latn` strings. YouTube has no Łacinka, so in that language the
/// app asks it for Belarusian and rewrites its labels (view counts, upload
/// dates, shelf titles) with this.
enum BelarusianLacinka {
    private static let plain: [Character: String] = [
        "а": "a", "б": "b", "в": "v", "г": "h", "ґ": "g", "д": "d", "ж": "ž", "з": "z",
        "і": "i", "й": "j", "к": "k", "м": "m", "н": "n", "о": "o", "п": "p", "р": "r",
        "с": "s", "т": "t", "у": "u", "ў": "ŭ", "ф": "f", "х": "ch", "ц": "c", "ч": "č",
        "ш": "š", "ы": "y", "э": "e",
    ]
    /// Consonants that take an acute accent before a soft sign: зь сь нь ць.
    private static let softened: [Character: String] = ["з": "ź", "с": "ś", "н": "ń", "ц": "ć"]
    /// е ё ю я: "je" at the start of a syllable, "ie" after a consonant, "e" after л.
    private static let iotated: [Character: String] = ["е": "e", "ё": "o", "ю": "u", "я": "a"]
    private static let vowels = Set("аеёіоуыэюя")
    private static let apostrophes: Set<Character> = ["'", "’"]
    /// Unit symbols are international in the Latin script.
    private static let latinSymbols = ["Гц": "Hz", "кГц": "kHz"]
    private static let softening = Set("ьіеёюя")
    private static let labials: Set<String> = ["в", "м", "п", "б", "ф"]
    /// Assimilative softness, which official Cyrillic leaves unwritten but
    /// classical Łacinka marks: these consonants are soft before the listed
    /// soft consonants ("дз" counts as one).
    private static let assimilatesBefore: [String: Set<String>] = [
        "с": Self.labials.union(["с", "з", "ц", "н", "л", "дз"]),
        "з": Self.labials.union(["с", "з", "ц", "н", "л", "дз"]),
        "дз": Self.labials.union(["ц", "дз"]),
        "ц": Self.labials.union(["ц", "дз"]),
        "н": ["н", "ц", "дз"],
    ]

    /// Whether the text has any Cyrillic letter to rewrite.
    static func containsCyrillic(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x0400 ... 0x04FF).contains($0.value) }
    }

    /// The text in Łacinka. Anything that isn't Belarusian Cyrillic stays.
    static func transliterate(_ text: String) -> String {
        guard self.containsCyrillic(text) else { return text }
        // Words never affect each other, so unit symbols can be swapped whole.
        var result = ""
        var word = ""
        for character in text {
            if character.isLetter || character.isNumber || character == "_" || self.apostrophes.contains(character) {
                word.append(character)
            } else {
                result += self.transliterateWord(word)
                word = ""
                result.append(character)
            }
        }
        result += self.transliterateWord(word)
        return result
    }

    private static func transliterateWord(_ word: String) -> String {
        guard !word.isEmpty else { return "" }
        if let symbol = self.latinSymbols[word] {
            return symbol
        }
        return self.transliterateRun(Array(word))
    }

    private static func lower(_ character: Character) -> Character {
        Character(character.lowercased())
    }

    private static func isCyrillicLetter(_ character: Character) -> Bool {
        let lower = self.lower(character)
        return self.plain[lower] != nil || self.iotated[lower] != nil || lower == "л" || lower == "ь"
    }

    private static func applyCase(_ latin: String, source: Character, wordIsUpper: Bool) -> String {
        guard source.isUppercase else { return latin }
        return wordIsUpper ? latin.uppercased() : latin.prefix(1).uppercased() + latin.dropFirst()
    }

    /// True when the Cyrillic word around `index` has two or more letters, all capitals.
    private static func wordIsUppercase(_ text: [Character], _ index: Int) -> Bool {
        var start = index
        while start > 0, self.isCyrillicLetter(text[start - 1]) {
            start -= 1
        }
        var end = index
        while end < text.count, self.isCyrillicLetter(text[end]) {
            end += 1
        }
        let letters = text[start ..< end].filter(\.isLetter)
        return letters.count > 1 && letters.allSatisfy(\.isUppercase)
    }

    /// The consonant starting at `index` ("дз" counts as one) and its length.
    private static func consonant(_ lowered: [Character], _ index: Int) -> (String, Int) {
        if index + 1 < lowered.count, lowered[index] == "д", lowered[index + 1] == "з" {
            return ("дз", 2)
        }
        return (index < lowered.count ? String(lowered[index]) : "", 1)
    }

    /// True when the consonant starting at `index` is soft, written or assimilated.
    private static func isSoft(_ lowered: [Character], _ index: Int) -> Bool {
        let (consonant, length) = self.consonant(lowered, index)
        let after = index + length
        if after < lowered.count, self.softening.contains(lowered[after]) {
            return true
        }
        guard let targets = self.assimilatesBefore[consonant], after < lowered.count else { return false }
        let (next, _) = self.consonant(lowered, after)
        return targets.contains(next) && self.isSoft(lowered, after)
    }

    /// True when the consonant at `index` is soft only because of the next one.
    private static func assimilated(_ lowered: [Character], _ index: Int) -> Bool {
        let (consonant, length) = self.consonant(lowered, index)
        let after = index + length
        guard let targets = self.assimilatesBefore[consonant],
              after < lowered.count,
              !self.softening.contains(lowered[after])
        else { return false }
        let (next, _) = self.consonant(lowered, after)
        return targets.contains(next) && self.isSoft(lowered, after)
    }

    private static func transliterateRun(_ text: [Character]) -> String {
        let lowered = text.map(self.lower)
        var out = ""
        var index = 0
        while index < text.count {
            let character = text[index]
            let lower = lowered[index]
            let following: Character? = index + 1 < text.count ? lowered[index + 1] : nil
            let previous: Character? = index > 0 ? lowered[index - 1] : nil
            let upperWord = character.isUppercase && self.wordIsUppercase(text, index)

            // The "з" of "дз" is where "дз" starts for softness purposes.
            let start = lower == "з" && previous == "д" ? index - 1 : index
            if let soft = self.softened[lower], following != "ь", self.assimilated(lowered, start) {
                out += self.applyCase(soft, source: character, wordIsUpper: upperWord)
                index += 1
                continue
            }

            if self.apostrophes.contains(character),
               let previous, self.isCyrillicLetter(previous),
               let following, self.iotated[following] != nil || following == "і"
            {
                // The apostrophe only marks a "j". е ё ю я write it themselves;
                // і doesn't, so it goes here ("сям'і" → "siamji").
                if following == "і" {
                    let next = text[index + 1]
                    out += self.applyCase(
                        "j", source: next, wordIsUpper: next.isUppercase && self.wordIsUppercase(text, index + 1)
                    )
                }
                index += 1
                continue
            }

            if lower == "л" {
                if following == "ь" {
                    out += self.applyCase("l", source: character, wordIsUpper: upperWord)
                    index += 2
                    continue
                }
                let soft = following.map { self.iotated[$0] != nil || $0 == "і" } ?? false
                out += self.applyCase(soft ? "l" : "ł", source: character, wordIsUpper: upperWord)
            } else if let vowel = self.iotated[lower] {
                let latin: String = if previous == "л" {
                    vowel
                } else if let previous, self.plain[previous] != nil, !self.vowels.contains(previous),
                          previous != "й", previous != "ў"
                {
                    "i" + vowel
                } else {
                    "j" + vowel
                }
                out += self.applyCase(latin, source: character, wordIsUpper: upperWord)
            } else if let soft = self.softened[lower], following == "ь" {
                out += self.applyCase(soft, source: character, wordIsUpper: upperWord)
                index += 2
                continue
            } else if lower == "ь" {
                // Softness after other consonants has no Łacinka letter.
            } else if let latin = self.plain[lower] {
                out += self.applyCase(latin, source: character, wordIsUpper: upperWord)
            } else {
                out.append(character)
            }
            index += 1
        }
        return out
    }
}
