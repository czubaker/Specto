import Foundation
import Testing
@testable import Specto

@Suite("Streams the system's player can open")
struct YouTubeDirectStreamTests {
    private static let manifest = "https://manifest.googlevideo.com/api/manifest/hls_variant/id/test/file/index.m3u8"

    private static func player(
        status: String = "OK",
        reason: String? = nil,
        manifest: String? = YouTubeDirectStreamTests.manifest,
        details: [String: Any] = ["title": "A Video", "author": "A Channel", "lengthSeconds": "213"]
    ) -> [String: Any] {
        var playability: [String: Any] = ["status": status]
        playability["reason"] = reason
        var response: [String: Any] = ["playabilityStatus": playability, "videoDetails": details]
        if let manifest {
            response["streamingData"] = ["hlsManifestUrl": manifest]
        }
        return response
    }

    // MARK: Player response

    @Test("A playable video gives its manifest, title, channel and length")
    func playable() throws {
        let stream = try YouTubeDirectStreamParser.stream(fromPlayer: Self.player(), videoId: "video-1")

        #expect(stream.videoId == "video-1")
        #expect(stream.manifestURL.absoluteString == Self.manifest)
        #expect(stream.title == "A Video")
        #expect(stream.channelName == "A Channel")
        #expect(stream.duration == 213)
        #expect(!stream.isLive)
    }

    @Test("A live stream has no length")
    func live() throws {
        let response = Self.player(details: ["title": "Live", "lengthSeconds": "0", "isLive": true])
        let stream = try YouTubeDirectStreamParser.stream(fromPlayer: response, videoId: "live-1")

        #expect(stream.isLive)
        #expect(stream.duration == nil)
    }

    @Test("A video YouTube won't play signed out carries YouTube's reason")
    func notPlayable() {
        let response = Self.player(status: "LOGIN_REQUIRED", reason: "Sign in to confirm your age", manifest: nil)

        #expect(throws: YouTubeDirectStreamError.notPlayable(reason: "Sign in to confirm your age")) {
            try YouTubeDirectStreamParser.stream(fromPlayer: response, videoId: "video-1")
        }
    }

    @Test("A response with no playability status is not playable")
    func missingStatus() {
        #expect(throws: YouTubeDirectStreamError.notPlayable(reason: nil)) {
            try YouTubeDirectStreamParser.stream(fromPlayer: [:], videoId: "video-1")
        }
    }

    @Test("A playable video without an HLS manifest has no stream")
    func noManifest() {
        #expect(throws: YouTubeDirectStreamError.noStream) {
            try YouTubeDirectStreamParser.stream(fromPlayer: Self.player(manifest: nil), videoId: "video-1")
        }
    }

    @Test("Only HTTPS manifests on YouTube's media hosts are accepted", arguments: [
        "https://example.org/index.m3u8",
        "http://manifest.googlevideo.com/index.m3u8",
        "https://googlevideo.com.example.org/index.m3u8",
        "not a url",
    ])
    func foreignManifest(url: String) {
        #expect(throws: YouTubeDirectStreamError.noStream) {
            try YouTubeDirectStreamParser.stream(fromPlayer: Self.player(manifest: url), videoId: "video-1")
        }
    }

    // MARK: HLS manifest

    private static let multivariant = """
    #EXTM3U
    #EXT-X-INDEPENDENT-SEGMENTS
    #EXT-X-MEDIA:URI="https://manifest.googlevideo.com/hls_playlist/itag/233/a,b/index.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES,AUTOSELECT=YES
    #EXT-X-MEDIA:URI="https://manifest.googlevideo.com/hls_playlist/itag/234/a,b/index.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Default",DEFAULT=YES,AUTOSELECT=YES
    #EXT-X-MEDIA:URI="https://manifest.googlevideo.com/hls_playlist/itag/234/de/index.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Deutsch",LANGUAGE="de-DE",DEFAULT=NO,AUTOSELECT=YES
    #EXT-X-MEDIA:URI="https://www.youtube.com/api/timedtext?v=test",TYPE=SUBTITLES,GROUP-ID="vtt",NAME="English",LANGUAGE="en",DEFAULT=NO
    #EXT-X-MEDIA:URI="https://example.org/evil.m3u8",TYPE=AUDIO,GROUP-ID="234",NAME="Elsewhere",DEFAULT=NO
    #EXT-X-STREAM-INF:BANDWIDTH=300694,CODECS="avc1.4D4015,mp4a.40.5",RESOLUTION=426x240,AUDIO="233"
    https://manifest.googlevideo.com/hls_playlist/itag/229/index.m3u8
    #EXT-X-STREAM-INF:BANDWIDTH=385245,CODECS="avc1.4D4015,mp4a.40.2",RESOLUTION=426x240,AUDIO="234"
    https://manifest.googlevideo.com/hls_playlist/itag/230/index.m3u8
    """

    @Test("Sound-only playlists come full-rate first, and only audio from YouTube's hosts")
    func audioRenditions() {
        let renditions = HLSMultivariantPlaylistParser.audioRenditions(in: Self.multivariant)

        #expect(renditions.map(\.groupID) == ["234", "234", "233"])
        #expect(renditions.map(\.isHighQuality) == [true, true, false])
        #expect(renditions.map(\.language) == [nil, "de-DE", nil])
        #expect(renditions[0].isDefault)
        #expect(renditions[0].url.absoluteString == "https://manifest.googlevideo.com/hls_playlist/itag/234/a,b/index.m3u8")
    }

    @Test("Picture heights come tallest first, each once")
    func videoHeights() {
        let manifest = """
        #EXTM3U
        #EXT-X-STREAM-INF:BANDWIDTH=500000,CODECS="avc1.4d400c,mp4a.40.5",RESOLUTION=256x144,AUDIO="233"
        https://manifest.googlevideo.com/a
        #EXT-X-STREAM-INF:BANDWIDTH=4000000,CODECS="avc1.640028,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="234"
        https://manifest.googlevideo.com/b
        #EXT-X-STREAM-INF:BANDWIDTH=4500000,CODECS="vp09.00.40.08,mp4a.40.2",RESOLUTION=1920x1080,AUDIO="234"
        https://manifest.googlevideo.com/c
        #EXT-X-STREAM-INF:BANDWIDTH=2000000,CODECS="avc1.64001f,mp4a.40.2",RESOLUTION=1280x720,AUDIO="234"
        https://manifest.googlevideo.com/d
        #EXT-X-STREAM-INF:BANDWIDTH=100000,CODECS="mp4a.40.2"
        https://manifest.googlevideo.com/e
        """

        #expect(HLSMultivariantPlaylistParser.videoHeights(in: manifest) == [1080, 720, 144])
        #expect(HLSMultivariantPlaylistParser.videoHeights(in: "#EXTM3U").isEmpty)
    }

    @Test("The preview pictures' address is kept when the response gives one")
    func storyboard() throws {
        var response = Self.player()
        #expect(try YouTubeDirectStreamParser.stream(fromPlayer: response, videoId: "v").storyboardSpec == nil)

        response["storyboards"] = ["playerStoryboardSpecRenderer": ["spec": "https://i.ytimg.com/sb/v/storyboard3_L$L/$N.jpg|48#27#100#10#10#0#default#x"]]
        let spec = try YouTubeDirectStreamParser.stream(fromPlayer: response, videoId: "v").storyboardSpec
        #expect(spec?.hasPrefix("https://i.ytimg.com/sb/") == true)
    }

    @Test("A quoted attribute value keeps its commas")
    func quotedAttributes() {
        let attributes = HLSMultivariantPlaylistParser.attributes(
            in: #"#EXT-X-STREAM-INF:BANDWIDTH=385245,CODECS="avc1.4D4015,mp4a.40.2",RESOLUTION=426x240,AUDIO="234""#
        )

        #expect(attributes == [
            "BANDWIDTH": "385245",
            "CODECS": "avc1.4D4015,mp4a.40.2",
            "RESOLUTION": "426x240",
            "AUDIO": "234",
        ])
    }

    @Test("The sound to play is the full-rate default, or the asked-for language when the video has it")
    func audioChoice() throws {
        var stream = try YouTubeDirectStreamParser.stream(fromPlayer: Self.player(), videoId: "video-1")
        stream.audioPlaylists = HLSMultivariantPlaylistParser.audioRenditions(in: Self.multivariant)

        #expect(stream.audioURL().absoluteString.contains("/itag/234/a,b/"))
        #expect(stream.audioURL(preferring: "de").absoluteString.contains("/itag/234/de/"))
        #expect(stream.audioURL(preferring: "ja").absoluteString.contains("/itag/234/a,b/"))
    }

    @Test("Without sound-only playlists the manifest itself is played")
    func manifestFallback() throws {
        let stream = try YouTubeDirectStreamParser.stream(fromPlayer: Self.player(), videoId: "video-1")

        #expect(stream.audioURL() == stream.manifestURL)
    }

    @Test("Only low-rate sound is still sound")
    func lowRateOnly() throws {
        var stream = try YouTubeDirectStreamParser.stream(fromPlayer: Self.player(), videoId: "video-1")
        stream.audioPlaylists = HLSMultivariantPlaylistParser.audioRenditions(in: """
        #EXTM3U
        #EXT-X-MEDIA:URI="https://manifest.googlevideo.com/hls_playlist/itag/233/index.m3u8",TYPE=AUDIO,GROUP-ID="233",NAME="Default",DEFAULT=YES
        #EXT-X-STREAM-INF:BANDWIDTH=300694,CODECS="avc1.4D4015,mp4a.40.5",AUDIO="233"
        https://manifest.googlevideo.com/hls_playlist/itag/229/index.m3u8
        """)

        #expect(stream.audioURL().absoluteString.contains("/itag/233/"))
    }

    // MARK: Request

    @Test("The player request presents YouTube's iPhone app and carries no account")
    func request() throws {
        let request = try YouTubeStreamResolver.playerRequest(videoId: "video-1", language: "cs")

        #expect(request.httpMethod == "POST")
        #expect(request.url?.host == "www.youtube.com")
        #expect(request.url?.path == "/youtubei/v1/player")
        #expect(request.value(forHTTPHeaderField: "X-YouTube-Client-Name") == "5")
        #expect(request.value(forHTTPHeaderField: "User-Agent")?.hasPrefix("com.google.ios.youtube/") == true)
        #expect(request.value(forHTTPHeaderField: "Cookie") == nil)
        #expect(request.value(forHTTPHeaderField: "Authorization") == nil)

        let body = try #require(request.httpBody)
        let json = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
        let client = try #require((json["context"] as? [String: Any])?["client"] as? [String: Any])
        #expect(json["videoId"] as? String == "video-1")
        #expect(client["clientName"] as? String == "IOS")
        #expect(client["hl"] as? String == "cs")
    }
}
