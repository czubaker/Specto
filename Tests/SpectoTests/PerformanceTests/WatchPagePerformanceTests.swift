import XCTest
import YouTubeAskCore
@testable import Specto

/// The two parses every watch page of a signed-in account runs over the same `next` response,
/// on a body of about 1 MB.
final class WatchPagePerformanceTests: XCTestCase {
    func testWatchNextParsingPerformance() throws {
        let body = try self.makeWatchNextBody()

        measure {
            let json = try? JSONSerialization.jsonObject(with: body) as? [String: Any]
            XCTAssertFalse(WatchNextParser.parse(json ?? [:]).related.isEmpty)
        }
    }

    func testAskBootstrapDecodingPerformance() throws {
        let body = try self.makeWatchNextBody()

        measure {
            XCTAssertNotNil(try? YouTubeAskParser.parseBootstrap(from: YouTubeAskWireDecoder.decode(body)))
        }
    }

    /// The watch page fixture with its related videos repeated, and an Ask panel.
    private func makeWatchNextBody() throws -> Data {
        let url = try XCTUnwrap(Bundle.module.url(forResource: "youtube_watch_next", withExtension: "json"))
        var root = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
        var contents = try XCTUnwrap(root["contents"] as? [String: Any])
        var columns = try XCTUnwrap(contents["twoColumnWatchNextResults"] as? [String: Any])
        var secondary = try XCTUnwrap(columns["secondaryResults"] as? [String: Any])
        var related = try XCTUnwrap(secondary["secondaryResults"] as? [String: Any])
        let items = try XCTUnwrap(related["results"] as? [Any])

        related["results"] = Array(repeating: items, count: 55).flatMap(\.self)
        secondary["secondaryResults"] = related
        columns["secondaryResults"] = secondary
        contents["twoColumnWatchNextResults"] = columns
        root["contents"] = contents
        root["engagementPanels"] = [[
            "engagementPanelSectionListRenderer": [
                "panelIdentifier": "PAyouchat",
                "continuationEndpoint": [
                    "continuationCommand": [
                        "request": "CONTINUATION_REQUEST_TYPE_GET_PANEL",
                        "token": "fixture-panel-continuation",
                    ],
                ],
            ],
        ]]
        return try JSONSerialization.data(withJSONObject: root)
    }
}
