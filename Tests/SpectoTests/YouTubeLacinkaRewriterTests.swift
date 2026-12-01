import Foundation
import Testing
@testable import Specto

/// YouTube's labels in a Belarusian response turn into Łacinka; what people
/// wrote stays as written.
@Suite("YouTube Łacinka rewriter", .tags(.service))
struct YouTubeLacinkaRewriterTests {
    private static func runs(_ texts: [(String, Bool)]) -> [String: Any] {
        ["runs": texts.map { text, isLink -> [String: Any] in
            isLink ? ["text": text, "navigationEndpoint": ["browseEndpoint": ["browseId": "UC1"]]] : ["text": text]
        }]
    }

    @Test("A video's counts and date change, its title and channel don't")
    func videoRendererLabels() throws {
        let json: [String: Any] = ["videoRenderer": [
            "title": Self.runs([("Дзень нараджэння", false)]),
            "ownerText": Self.runs([("Канал Тры", true)]),
            "viewCountText": ["simpleText": "1 234 праглядаў"],
            "shortViewCountText": ["simpleText": "1,2 тыс. праглядаў"],
            "publishedTimeText": ["simpleText": "3 дні таму"],
        ]]

        let renderer = try #require(YouTubeLacinkaRewriter.rewrite(json)["videoRenderer"] as? [String: Any])

        #expect(YouTubeItemParser.text(from: renderer["title"]) == "Дзень нараджэння")
        #expect(YouTubeItemParser.text(from: renderer["ownerText"]) == "Канал Тры")
        #expect(YouTubeItemParser.text(from: renderer["shortViewCountText"]) == "1,2 tys. prahladaŭ")
        #expect(YouTubeItemParser.text(from: renderer["publishedTimeText"]) == "3 dni tamu")
    }

    @Test("A shelf title in Russian stays; a Belarusian one changes")
    func shelfTitles() throws {
        let json: [String: Any] = ["contents": [
            ["musicCarouselShelfBasicHeaderRenderer": ["title": Self.runs([("Все хиты", false)])]],
            ["musicCarouselShelfBasicHeaderRenderer": ["title": Self.runs([("Новыя альбомы і сінглы", false)])]],
        ]]

        let contents = try #require(YouTubeLacinkaRewriter.rewrite(json)["contents"] as? [[String: Any]])
        let titles = contents.map {
            YouTubeItemParser.text(from: ($0["musicCarouselShelfBasicHeaderRenderer"] as? [String: Any])?["title"])
        }

        #expect(titles == ["Все хиты", "Novyja albomy i sinhły"])
    }

    @Test("A song's subtitle changes its kind and plays, not its artists")
    func songSubtitle() throws {
        let column: [String: Any] = ["musicResponsiveListItemFlexColumnRenderer": ["text": Self.runs([
            ("Песня", false), (" • ", false), ("Песняры", true), (" і ", false), ("Маша", false),
            (" • ", false), ("2,5 млрд прайграванняў", false),
        ])]]
        let json: [String: Any] = ["musicResponsiveListItemRenderer": ["flexColumns": [column]]]

        let rewritten = YouTubeLacinkaRewriter.rewrite(json)
        let columns = try #require(
            (rewritten["musicResponsiveListItemRenderer"] as? [String: Any])?["flexColumns"] as? [[String: Any]]
        )
        let text = (columns.first?["musicResponsiveListItemFlexColumnRenderer"] as? [String: Any])?["text"]

        #expect(YouTubeItemParser.text(from: text) == "Pieśnia • Песняры i Маша • 2,5 młrd prajhravańniaŭ")
    }

    @Test("Parts of one mixed string change on their own")
    func mixedStringParts() throws {
        let json: [String: Any] = ["listItemViewModel": [
            "subtitle": ["content": "\u{200E}\u{2068}@handle\u{2069} • \u{2068}335 тыс. падпісчыкаў\u{2069}"],
        ]]

        let subtitle = try #require(
            (YouTubeLacinkaRewriter.rewrite(json)["listItemViewModel"] as? [String: Any])?["subtitle"]
        )

        #expect(YouTubeItemParser.text(from: subtitle) == "\u{200E}\u{2068}@handle\u{2069} • \u{2068}335 tys. padpisčykaŭ\u{2069}")
    }

    @Test("A lockup's channel row stays; its stats row changes")
    func lockupMetadataRows() throws {
        let parts: (String) -> [String: Any] = { ["metadataParts": [["text": ["content": $0]]]] }
        let json: [String: Any] = ["contentMetadataViewModel": ["metadataRows": [
            parts("Хто такія"),
            parts("21 млн праглядаў"),
            parts("Трансляцыя была 2 тыдні таму"),
        ]]]

        let rows = try #require(
            (YouTubeLacinkaRewriter.rewrite(json)["contentMetadataViewModel"] as? [String: Any])?["metadataRows"]
                as? [[String: Any]]
        )
        let texts = rows.map {
            (($0["metadataParts"] as? [[String: Any]])?.first?["text"] as? [String: Any])?["content"] as? String
        }

        #expect(texts == ["Хто такія", "21 młn prahladaŭ", "Tranślacyja była 2 tydni tamu"])
    }

    @Test("Belarusian and Czech kind words aren't taken for artists", arguments: [
        "Песня", "Выканаўца", "Плэй-ліст", "Pieśnia", "Vykanaŭca", "Skladba", "Epizoda",
    ])
    func kindWordsAreMetadata(word: String) {
        #expect(ParsingHelpers.isMetadataText(word))
    }

    @Test("Responses stay as they are outside Łacinka")
    func inactiveLeavesResponse() {
        let json: [String: Any] = ["viewCountText": ["simpleText": "3 дні таму"]]
        let previous = AppLocalization.overrideLanguageCode
        defer { AppLocalization.overrideLanguageCode = previous }
        AppLocalization.overrideLanguageCode = "be"

        let rewritten = YouTubeLacinkaRewriter.rewriteIfActive(json)

        #expect(YouTubeItemParser.text(from: rewritten["viewCountText"]) == "3 дні таму")
    }
}
