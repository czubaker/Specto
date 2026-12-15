import JavaScriptCore
import Testing
@testable import Specto

/// A live stream's window, as the watch page's scripts read it on every platform: from
/// YouTube's own player, in the media element's time, with the element's seekable range as the
/// fallback where the player doesn't answer. The element's range alone is not the stream's:
/// its end can stand an hour past what plays (measured on an iPad and on the Mac, 2026-12-14).
@Suite("YouTube watch live window script", .tags(.service))
@MainActor
struct YouTubeWatchLiveWindowScriptTests {
    /// A stream whose media element reports a seekable range ending an hour past the head.
    private static let staleElement = """
    video.duration = Infinity;
    video.currentTime = 1400;
    video.seekable.start = function() { return 0; };
    video.seekable.end = function() { return 5000; };
    """

    private func context(setup: String) throws -> JSContext {
        let context = try YouTubeWatchScriptTests().makeGenerationObserverContext(videoId: "abc", setup: setup)
        self.update(context)
        return context
    }

    /// Has the observer report again.
    private func update(_ context: JSContext) {
        context.evaluateScript("listeners.waiting({ type: 'waiting', currentTarget: video });")
    }

    private func last(_ field: String, in context: JSContext) -> JSValue {
        context.evaluateScript("messages[messages.length - 1].\(field)")
    }

    @Test("At the live head the window ends where playback is")
    func windowAtTheLiveHead() throws {
        let context = try self.context(setup: Self.staleElement + """
        var progressState = { current: 1400, seekableStart: 0, seekableEnd: 1400, isAtLiveHead: true };
        player.getProgressState = function() { return progressState; };
        player.getPlayerResponse = function() { return { videoDetails: { isLiveDvrEnabled: true } }; };
        """)

        #expect(self.last("isLiveDvr", in: context).toBool())
        #expect(self.last("duration", in: context).toDouble() == 1400)
        #expect(self.last("progress", in: context).toDouble() == 1400)
        #expect(context.evaluateScript("window.__spectoLiveWindowEnd").toDouble() == 1400)
    }

    @Test("Behind the head the window is the player's, moved into the element's time")
    func windowBehindTheHead() throws {
        let context = try self.context(setup: Self.staleElement + """
        video.currentTime = 2000;
        var progressState = { current: 1000, seekableStart: 0, seekableEnd: 1400, isAtLiveHead: false };
        player.getProgressState = function() { return progressState; };
        """)

        #expect(self.last("isLiveDvr", in: context).toBool())
        #expect(self.last("duration", in: context).toDouble() == 1400)
        #expect(self.last("progress", in: context).toDouble() == 1000)
        #expect(context.evaluateScript("window.__spectoLiveWindowStart").toDouble() == 1000)
        #expect(context.evaluateScript("window.__spectoLiveWindowEnd").toDouble() == 2400)
        // A seek writes the element's time within the player's window.
        #expect(context.evaluateScript(YouTubeWatchWebView.firstSeekableScript).toDouble() == 1000)
        #expect(context.evaluateScript(YouTubeWatchWebView.lastSeekableScript).toDouble() == 2400)
    }

    @Test("The last window stays while the player has no numbers")
    func windowHeldThroughAJump() throws {
        let context = try self.context(setup: Self.staleElement + """
        var progressState = { current: 1400, seekableStart: 0, seekableEnd: 1400, isAtLiveHead: true };
        player.getProgressState = function() { return progressState; };
        """)

        context.evaluateScript("progressState = { current: Infinity }; video.currentTime = 1405;")
        self.update(context)

        #expect(self.last("isLiveDvr", in: context).toBool())
        #expect(self.last("duration", in: context).toDouble() == 1405)
        #expect(self.last("progress", in: context).toDouble() == 1405)
    }

    @Test("A stream that can't be rewound has no window")
    func noWindowWithoutDvr() throws {
        let context = try self.context(setup: Self.staleElement + """
        var progressState = { current: 1400, seekableStart: 0, seekableEnd: 1400, isAtLiveHead: true };
        player.getProgressState = function() { return progressState; };
        player.getPlayerResponse = function() { return { videoDetails: { isLiveDvrEnabled: false } }; };
        """)

        #expect(!self.last("isLiveDvr", in: context).toBool())
        #expect(self.last("duration", in: context).toDouble() == 0)
        #expect(context.evaluateScript("window.__spectoLiveWindowStart === null").toBool())
    }

    @Test("Where the player doesn't answer, the window is the media element's range")
    func elementRangeIsTheFallback() throws {
        let context = try self.context(setup: """
        video.duration = Infinity;
        video.currentTime = 1300;
        video.seekable.start = function() { return 1000; };
        video.seekable.end = function() { return 1600; };
        """)

        #expect(self.last("isLiveDvr", in: context).toBool())
        #expect(self.last("duration", in: context).toDouble() == 600)
        #expect(self.last("progress", in: context).toDouble() == 300)
        #expect(context.evaluateScript("window.__spectoLiveWindowEnd === null").toBool())
        #expect(context.evaluateScript(YouTubeWatchWebView.firstSeekableScript).toDouble() == 1000)
        #expect(context.evaluateScript(YouTubeWatchWebView.lastSeekableScript).toDouble() == 1600)
    }

    @Test("A video that isn't live is read as before")
    func videoIsUntouched() throws {
        let context = try self.context(setup: """
        video.currentTime = 40;
        player.getProgressState = function() {
            return { current: 40, seekableStart: 0, seekableEnd: 100, isAtLiveHead: false };
        };
        """)

        #expect(!self.last("isLiveDvr", in: context).toBool())
        #expect(self.last("duration", in: context).toDouble() == 100)
        #expect(self.last("progress", in: context).toDouble() == 40)
        #expect(context.evaluateScript("window.__spectoLiveWindowStart === null").toBool())
    }

    @Test("The player isn't asked during an ad: it then describes the ad")
    func notDuringAnAd() {
        #expect(YouTubeWatchWebView.observerScript.contains("if (isLive && !isAdShowing()) {"))
    }

    @Test("Live goes to the head by YouTube's own call, and says where there is none")
    func seekToLiveHead() throws {
        let context = try #require(JSContext())
        context.evaluateScript("""
        var calls = [];
        var player = {
            seekToLiveHead: function() { calls.push('seekToLiveHead'); },
            playVideo: function() { calls.push('playVideo'); }
        };
        var document = { getElementById: function(id) { return id === 'movie_player' ? player : null; } };
        """)

        #expect(context.evaluateScript(YouTubeWatchWebView.seekToLiveHeadScript).toBool())
        #expect(context.evaluateScript("calls.join(',')").toString() == "seekToLiveHead,playVideo")

        context.evaluateScript("player = {};")
        #expect(!context.evaluateScript(YouTubeWatchWebView.seekToLiveHeadScript).toBool())
    }
}
