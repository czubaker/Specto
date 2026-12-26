import Foundation

/// Romanizes Chinese, Hindi, Thai and Bengali text using macOS's built-in CFStringTokenizer.
enum TokenizerRomanizer {
    /// - Parameter language: The language the text is read as, such as "zh".
    static func romanize(_ text: String, language: String) -> String? {
        let cfText = text as CFString
        let nsText = text as NSString
        let range = CFRangeMake(0, CFStringGetLength(cfText))
        let locale = Locale(identifier: language) as CFLocale

        guard let tokenizer = CFStringTokenizerCreate(
            kCFAllocatorDefault,
            cfText,
            range,
            kCFStringTokenizerUnitWord,
            locale
        ) else {
            return nil
        }

        var result = ""
        var tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)

        while tokenType != [] {
            if let latin = CFStringTokenizerCopyCurrentTokenAttribute(
                tokenizer,
                kCFStringTokenizerAttributeLatinTranscription
            ) as? String {
                if !result.isEmpty {
                    result += " "
                }
                result += latin
            } else {
                // Token ranges count UTF-16 units: as offsets into the String they run past its
                // end after an emoji or a combining mark, and trap.
                let tokenRange = CFStringTokenizerGetCurrentTokenRange(tokenizer)
                result += nsText.substring(with: NSRange(
                    location: tokenRange.location,
                    length: tokenRange.length
                ))
            }
            tokenType = CFStringTokenizerAdvanceToNextToken(tokenizer)
        }

        let trimmed = result.trimmingCharacters(in: .whitespaces)
        return trimmed.isEmpty ? nil : trimmed
    }
}
