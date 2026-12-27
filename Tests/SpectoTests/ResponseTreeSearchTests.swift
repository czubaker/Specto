import Foundation
import Testing
@testable import Specto

@Suite(.tags(.parser))
struct ResponseTreeSearchTests {
    @Test("Finds first nested dictionary by key")
    func findsFirstNestedDictionaryByKey() {
        let response: [String: Any] = [
            "outer": [
                "items": [
                    ["ignored": true],
                    ["targetRenderer": ["title": "Match"]],
                ],
            ],
        ]

        let dictionary = ResponseTreeSearch.firstDictionary(named: "targetRenderer", in: response)

        #expect(dictionary?["title"] as? String == "Match")
    }

    @Test("Detects nested keys")
    func detectsNestedKeys() {
        let response: [String: Any] = [
            "actions": [[
                "command": [
                    "deletePlaylistEndpoint": ["playlistId": "VL123"],
                ],
            ]],
        ]

        #expect(ResponseTreeSearch.containsKey("deletePlaylistEndpoint", in: response))
        #expect(!ResponseTreeSearch.containsKey("createPlaylistEndpoint", in: response))
    }

    @Test("Detects nested key or text in one pass")
    func detectsNestedKeyOrTextInOnePass() {
        let response: [String: Any] = [
            "outer": [[
                "command": [
                    "url": "https://music.youtube.com/playlist/delete?list=VL123",
                ],
            ]],
        ]

        #expect(ResponseTreeSearch.containsAny(keys: ["missingRenderer"], text: "playlist/delete", in: response))
        #expect(!ResponseTreeSearch.containsAny(keys: ["missingRenderer"], text: "not-present", in: response))
    }
}
