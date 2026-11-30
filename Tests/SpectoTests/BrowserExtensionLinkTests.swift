import Foundation
import JavaScriptCore
import Testing
@testable import Specto

// MARK: - BrowserExtensionLinkTests

/// The Chrome extension picks which links to hand over in `links.js`, and
/// Specto opens them with `URLHandler`: two parsers that must agree, or a
/// tab closes on a link Specto then ignores (ADR-0059). These run the
/// extension's own script in JavaScriptCore.
@Suite("Chrome extension links")
struct BrowserExtensionLinkTests {
    static var extensionDirectory: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // SpectoTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
            .appendingPathComponent("Sources/Specto/BrowserExtensions/Specto for Chrome")
    }

    /// Links the extension hands to Specto, with what Specto opens.
    static let handedOver: [(String, URLHandler.ParsedContent)] = [
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ", .youtubeVideo(videoId: "dQw4w9WgXcQ")),
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&t=1m30s", .youtubeVideo(videoId: "dQw4w9WgXcQ", startTime: 90)),
        ("https://youtube.com/watch?feature=shared&v=dQw4w9WgXcQ", .youtubeVideo(videoId: "dQw4w9WgXcQ")),
        ("https://m.youtube.com/watch?v=dQw4w9WgXcQ", .youtubeVideo(videoId: "dQw4w9WgXcQ")),
        ("https://www.youtube.com/watch?v=dQw4w9WgXcQ&feature=youtu.be&t=42", .youtubeVideo(videoId: "dQw4w9WgXcQ", startTime: 42)),
        ("https://www.youtube.com/shorts/dQw4w9WgXcQ", .youtubeVideo(videoId: "dQw4w9WgXcQ")),
        ("https://www.youtube.com/live/dQw4w9WgXcQ?si=abc", .youtubeVideo(videoId: "dQw4w9WgXcQ")),
        ("https://www.youtube.com/embed/dQw4w9WgXcQ?start=30", .youtubeVideo(videoId: "dQw4w9WgXcQ", startTime: 30)),
        ("https://www.youtube.com/playlist?list=PLtest123", .youtubePlaylist(id: "PLtest123")),
        ("https://www.youtube.com/embed/videoseries?list=PLtest123", .youtubePlaylist(id: "PLtest123")),
        ("https://www.youtube.com/embed/live_stream?channel=UCtest123", .youtubeChannel(id: "UCtest123")),
        ("https://www.youtube.com/channel/UCtest123", .youtubeChannel(id: "UCtest123")),
        ("https://music.youtube.com/watch?v=dQw4w9WgXcQ&list=RDAMVM", .song(videoId: "dQw4w9WgXcQ")),
        ("https://music.youtube.com/playlist?list=PLtest123", .playlist(id: "PLtest123")),
        ("https://music.youtube.com/browse/MPREb_album", .album(id: "MPREb_album")),
        ("https://music.youtube.com/browse/OLAK5uy_album", .album(id: "OLAK5uy_album")),
        ("https://music.youtube.com/browse/VLPLtest123", .playlist(id: "PLtest123")),
        ("https://music.youtube.com/browse/UCartist", .artist(id: "UCartist")),
        ("https://music.youtube.com/browse/MPLAUCartist", .artist(id: "MPLAUCartist")),
        ("https://music.youtube.com/channel/UCartist", .artist(id: "UCartist")),
    ]

    /// YouTube pages the extension leaves in the browser.
    static let keptInBrowser = [
        "https://www.youtube.com/",
        "https://www.youtube.com/feed/subscriptions",
        "https://www.youtube.com/results?search_query=specto",
        "https://www.youtube.com/@handle",
        "https://www.youtube.com/shorts/",
        "https://www.youtube.com/watch",
        "https://www.youtube.com/watch?v=",
        "https://www.youtube.com/watch?v=bad%20id",
        "https://www.youtube.com/playlist",
        "https://www.youtube.com/embed/videoseries",
        "https://www.youtube.com/embed/live_stream?channel=notachannel",
        "https://music.youtube.com/",
        "https://music.youtube.com/explore",
        "https://music.youtube.com/library",
        "https://music.youtube.com/browse/FEmusic_home",
        "https://music.youtube.com/search?q=specto",
        "https://example.com/watch?v=dQw4w9WgXcQ",
        "https://www.youtube.com.example.com/watch?v=dQw4w9WgXcQ",
        "http://user@www.youtube.com/watch?v=dQw4w9WgXcQ",
        "not a link",
    ]

    private static func loadLinks() throws -> JSContext {
        let context = try #require(JSContext())
        var exception: String?
        context.exceptionHandler = { _, value in
            exception = value?.toString()
        }
        let script = try String(contentsOf: Self.extensionDirectory.appendingPathComponent("links.js"), encoding: .utf8)
        context.evaluateScript(script)
        #expect(exception == nil)
        return context
    }

    private static func call(_ context: JSContext, _ function: String, _ argument: String) -> JSValue? {
        context.objectForKeyedSubscript("SpectoLinks")?
            .objectForKeyedSubscript(function)?
            .call(withArguments: [argument])
    }

    @Test("Every link the extension hands over opens the right page in Specto")
    func handedOverLinksOpen() throws {
        let context = try Self.loadLinks()
        for (link, expected) in Self.handedOver {
            let handoff = try #require(Self.call(context, "handoffURL", link)?.toString(), "\(link)")
            #expect(handoff.hasPrefix("specto://open?url="), "\(link)")
            let url = try #require(URL(string: handoff), "\(handoff)")
            #expect(URLHandler.parse(url) == expected, "\(link)")
        }
    }

    @Test("Other pages stay in the browser")
    func otherPagesStay() throws {
        let context = try Self.loadLinks()
        for link in Self.keptInBrowser {
            #expect(Self.call(context, "handoffURL", link)?.isNull == true, "\(link)")
        }
    }

    @Test("Following a link on YouTube keeps the user in the browser")
    func internalReferrers() throws {
        let context = try Self.loadLinks()
        for referrer in ["https://www.youtube.com/", "https://music.youtube.com/explore", "https://accounts.google.com/v3/signin"] {
            #expect(Self.call(context, "isInternalReferrer", referrer)?.toBool() == true, "\(referrer)")
        }
        for referrer in ["", "https://discord.com/channels/1", "https://www.google.com/search?q=specto"] {
            #expect(Self.call(context, "isInternalReferrer", referrer)?.toBool() == false, "\(referrer)")
        }
    }

    @Test("The manifest names files that exist, and every locale has every message")
    func manifestAndLocales() throws {
        let directory = Self.extensionDirectory
        let manifestData = try Data(contentsOf: directory.appendingPathComponent("manifest.json"))
        let manifest = try #require(JSONSerialization.jsonObject(with: manifestData) as? [String: Any])
        #expect(manifest["manifest_version"] as? Int == 3)

        var files: [String] = []
        if let background = manifest["background"] as? [String: Any], let worker = background["service_worker"] as? String {
            files.append(worker)
        }
        for script in manifest["content_scripts"] as? [[String: Any]] ?? [] {
            files.append(contentsOf: script["js"] as? [String] ?? [])
        }
        files.append(contentsOf: (manifest["icons"] as? [String: String] ?? [:]).values)
        #expect(!files.isEmpty)
        for file in files {
            #expect(FileManager.default.fileExists(atPath: directory.appendingPathComponent(file).path), "\(file)")
        }

        let locales = directory.appendingPathComponent("_locales")
        let english = try Self.messages(at: locales.appendingPathComponent("en/messages.json"))

        // __MSG_name__ in the manifest and getMessage("name") in the scripts.
        var used = Set<String>()
        let sources = try [String(data: manifestData, encoding: .utf8) ?? ""]
            + ["background.js", "content.js"].map { try String(contentsOf: directory.appendingPathComponent($0), encoding: .utf8) }
        for source in sources {
            for pattern in [#"__MSG_([A-Za-z0-9_]+)__"#, #"getMessage\(\s*"([A-Za-z0-9_]+)""#] {
                let regex = try NSRegularExpression(pattern: pattern)
                for match in regex.matches(in: source, range: NSRange(source.startIndex..., in: source)) {
                    if let range = Range(match.range(at: 1), in: source) {
                        used.insert(String(source[range]))
                    }
                }
            }
        }
        // showState() picks the action title with a ternary.
        used.formUnion(["actionPause", "actionResume"])
        #expect(used.isSubset(of: Set(english.keys)), "Missing in en: \(used.subtracting(english.keys).sorted())")

        let localeNames = try FileManager.default.contentsOfDirectory(atPath: locales.path).filter { !$0.hasPrefix(".") }
        #expect(localeNames.count > 1)
        for locale in localeNames {
            let messages = try Self.messages(at: locales.appendingPathComponent("\(locale)/messages.json"))
            #expect(Set(messages.keys) == Set(english.keys), "\(locale)")
        }
    }

    private static func messages(at url: URL) throws -> [String: Any] {
        try #require(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }
}
