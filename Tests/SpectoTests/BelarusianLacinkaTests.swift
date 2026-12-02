import Foundation
import Testing
@testable import Specto

@Suite("Belarusian Łacinka", .tags(.service))
struct BelarusianLacinkaTests {
    private var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    /// Every `be` string unit in the catalog with its generated `be-Latn` one.
    private func catalogPairs() throws -> [(be: String, lacinka: String)] {
        let url = self.repositoryRoot.appendingPathComponent("Sources/Specto/Resources/Localizable.xcstrings")
        let catalog = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        let strings = try #require(catalog["strings"] as? [String: [String: Any]])
        return strings.values.compactMap { entry in
            guard let localizations = entry["localizations"] as? [String: Any],
                  let be = Self.stringUnitValue(localizations["be"]),
                  let lacinka = Self.stringUnitValue(localizations["be-Latn"])
            else { return nil }
            return (be, lacinka)
        }
    }

    private static func stringUnitValue(_ localization: Any?) -> String? {
        ((localization as? [String: Any])?["stringUnit"] as? [String: Any])?["value"] as? String
    }

    @Test("Matches Scripts/belarusian-lacinka.py on every string in the catalog")
    func matchesCatalogGenerator() throws {
        let pairs = try self.catalogPairs()
        #expect(pairs.count > 900)
        let mismatches = pairs.filter { BelarusianLacinka.transliterate($0.be) != $0.lacinka }
        #expect(mismatches.isEmpty, "\(mismatches.prefix(5).map { "\($0.be) → \(BelarusianLacinka.transliterate($0.be)), expected \($0.lacinka)" })")
    }

    @Test("YouTube's view counts and upload dates", arguments: [
        ("1,2 тыс. праглядаў", "1,2 tys. prahladaŭ"),
        ("3 дні таму", "3 dni tamu"),
        ("10 тыс. падпісчыкаў", "10 tys. padpisčykaŭ"),
        ("Трансляцыя была 2 тыдні таму", "Tranślacyja była 2 tydni tamu"),
    ])
    func youtubeLabels(cyrillic: String, lacinka: String) {
        #expect(BelarusianLacinka.transliterate(cyrillic) == lacinka)
    }

    @Test("Text without Cyrillic stays as it is")
    func latinTextStays() {
        #expect(BelarusianLacinka.transliterate("1.2K views • 3 days ago") == "1.2K views • 3 days ago")
        #expect(BelarusianLacinka.containsCyrillic("Shorts") == false)
    }
}
