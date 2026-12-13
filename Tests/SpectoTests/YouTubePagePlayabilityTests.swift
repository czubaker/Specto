import JavaScriptCore
import Testing
@testable import Specto

@Suite("What YouTube's page says about playing a video", .tags(.service))
struct YouTubePagePlayabilityTests {
    // MARK: Reading the page's answer

    @Test("A refusal carries YouTube's word and its reason")
    func refusal() throws {
        let playability = try #require(YouTubePagePlayability(
            pageAnswer: #"{"status":"UNPLAYABLE","reason":"Join this channel to get access to members-only content."}"#
        ))

        #expect(!playability.isPlayable)
        #expect(playability.status == "UNPLAYABLE")
        #expect(playability.reason == "Join this channel to get access to members-only content.")
    }

    @Test("OK is the only answer that plays", arguments: [
        ("OK", true),
        ("UNPLAYABLE", false),
        ("LOGIN_REQUIRED", false),
        ("ERROR", false),
        ("LIVE_STREAM_OFFLINE", false),
        ("AGE_CHECK_REQUIRED", false),
        ("SOMETHING_NEW", false),
    ])
    func onlyOKPlays(status: String, plays: Bool) throws {
        let playability = try #require(YouTubePagePlayability(pageAnswer: #"{"status":"\#(status)","reason":""}"#))

        #expect(playability.isPlayable == plays)
        #expect(playability.reason == nil)
    }

    @Test("No answer yet is not a refusal", arguments: [nil, "", "null", "{}", #"{"status":""}"#, "not json"])
    func noAnswer(pageAnswer: String?) {
        #expect(YouTubePagePlayability(pageAnswer: pageAnswer) == nil)
    }

    @Test("A reason is trimmed, and a long one is cut")
    func reasonIsBounded() {
        let padded = YouTubePagePlayability(status: "ERROR", reason: "  Video unavailable \n")
        let long = YouTubePagePlayability(status: "ERROR", reason: String(repeating: "a", count: 5000))

        #expect(padded.reason == "Video unavailable")
        #expect(long.reason?.count == 300)
    }

    // MARK: Asking the page

    @Test("The page's refusal of the video asked about is returned")
    func scriptReturnsRefusal() throws {
        let answer = try self.ask(about: "abc", page: """
        player.response = {
            playabilityStatus: { status: 'UNPLAYABLE', reason: 'Join this channel.' },
            videoDetails: { videoId: 'abc' }
        };
        """)

        #expect(YouTubePagePlayability(pageAnswer: answer) == YouTubePagePlayability(status: "UNPLAYABLE", reason: "Join this channel."))
    }

    @Test("A refusal without the video's details is matched by what the player holds")
    func scriptMatchesByPlayerData() throws {
        let answer = try self.ask(about: "abc", page: """
        player.response = { playabilityStatus: { status: 'ERROR', reason: 'Video unavailable' } };
        player.data = { video_id: 'abc' };
        """)

        #expect(YouTubePagePlayability(pageAnswer: answer)?.status == "ERROR")
    }

    @Test("On a page that had another video, an answer that names no video is not taken for the new one")
    func scriptDistrustsPlayerDataAfterChangeInPage() throws {
        // The last video's refusal, still there, and the player already naming the new video.
        let page = """
        player.response = { playabilityStatus: { status: 'ERROR', reason: 'Video unavailable' } };
        player.data = { video_id: 'abc' };
        """

        let answer = try self.ask(about: "abc", page: page, matchesByPlayerData: false)

        #expect(answer?.isEmpty == true)
        #expect(YouTubePagePlayability(pageAnswer: answer) == nil)
    }

    @Test("On a page that had another video, an answer that names the new video is still taken")
    func scriptTrustsNamedAnswerAfterChangeInPage() throws {
        let answer = try self.ask(about: "abc", page: """
        player.response = {
            playabilityStatus: { status: 'UNPLAYABLE', reason: 'Join this channel.' },
            videoDetails: { videoId: 'abc' }
        };
        """, matchesByPlayerData: false)

        #expect(YouTubePagePlayability(pageAnswer: answer)?.status == "UNPLAYABLE")
    }

    @Test("The answer about another video is not this video's")
    func scriptIgnoresAnotherVideo() throws {
        let answer = try self.ask(about: "abc", page: """
        player.response = {
            playabilityStatus: { status: 'UNPLAYABLE', reason: 'Join this channel.' },
            videoDetails: { videoId: 'previous' }
        };
        player.data = { video_id: 'abc' };
        """)

        #expect(YouTubePagePlayability(pageAnswer: answer) == nil)
    }

    @Test("A page without a player, or a player without an answer, says nothing", arguments: [
        "player = null;",
        "player.getPlayerResponse = undefined;",
        "player.response = null;",
        "player.response = { videoDetails: { videoId: 'abc' } };",
        "player.getPlayerResponse = function() { throw new Error('not ready'); };",
    ])
    func scriptWithoutAnswer(page: String) throws {
        let answer = try self.ask(about: "abc", page: page)

        #expect(answer?.isEmpty == true)
        #expect(YouTubePagePlayability(pageAnswer: answer) == nil)
    }

    @Test("A video ID cannot end the script's string early")
    func scriptEscapesVideoID() throws {
        let answer = try self.ask(about: "a'; \"b\\", page: """
        player.response = { playabilityStatus: { status: 'OK' }, videoDetails: { videoId: 'a\\'; "b\\\\' } };
        """)

        #expect(YouTubePagePlayability(pageAnswer: answer)?.isPlayable == true)
    }

    /// Runs the script against a page whose player `page` sets up.
    private func ask(about videoId: String, page: String, matchesByPlayerData: Bool = true) throws -> String? {
        let context = try #require(JSContext())
        var thrown: String?
        context.exceptionHandler = { _, exception in thrown = exception?.toString() }
        context.evaluateScript("""
        var player = {
            response: null,
            data: null,
            getPlayerResponse: function() { return this.response; },
            getVideoData: function() { return this.data; }
        };
        var document = { getElementById: function(id) { return id === 'movie_player' ? player : null; } };
        """)
        context.evaluateScript(page)
        let result = context.evaluateScript(
            YouTubePagePlayability.script(videoId: videoId, matchesByPlayerData: matchesByPlayerData)
        )
        #expect(thrown == nil)
        return result?.isString == true ? result?.toString() : nil
    }
}
