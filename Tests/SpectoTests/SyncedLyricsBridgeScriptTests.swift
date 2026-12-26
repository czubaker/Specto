import JavaScriptCore
import Testing
@testable import Specto

// MARK: - SyncedLyricsBridgeScriptTests

@Suite(.serialized, .tags(.service))
struct SyncedLyricsBridgeScriptTests {
    @Test("A line's range ends with its duration or where the next line starts")
    func bridgeLineRangesEnd() {
        let lyrics = SyncedLyrics(lines: [
            SyncedLyricLine(timeInMs: 0, duration: 1000, text: "A", words: nil),
            SyncedLyricLine(timeInMs: 1000, duration: 1000, text: "B", words: nil),
        ], source: "Test")
        #expect(lyrics.bridgeLineRanges == [["startMs": 0, "endMs": 1000], ["startMs": 1000, "endMs": 2000]])

        let zeroDuration = SyncedLyrics(lines: [
            SyncedLyricLine(timeInMs: 0, duration: 0, text: "A", words: nil),
            SyncedLyricLine(timeInMs: 1000, duration: 0, text: "B", words: nil),
        ], source: "Test")
        #expect(zeroDuration.bridgeLineRanges == [["startMs": 0, "endMs": 1000], ["startMs": 1000, "endMs": Int.max]])

        let gapped = SyncedLyrics(lines: [
            SyncedLyricLine(timeInMs: 0, duration: 500, text: "A", words: nil),
            SyncedLyricLine(timeInMs: 1000, duration: 500, text: "B", words: nil),
        ], source: "Test")
        #expect(gapped.bridgeLineRanges == [["startMs": 0, "endMs": 500], ["startMs": 1000, "endMs": 1500]])

        let overlapping = SyncedLyrics(lines: [
            SyncedLyricLine(timeInMs: 0, duration: 3000, text: "A", words: nil),
            SyncedLyricLine(timeInMs: 2000, duration: 1000, text: "B", words: nil),
        ], source: "Test")
        #expect(overlapping.bridgeLineRanges == [["startMs": 0, "endMs": 2000], ["startMs": 2000, "endMs": 3000]])
    }

    @Test("A lyrics offset moves every line's range by the same amount")
    func lyricsOffsetShiftsLineRanges() {
        let lyrics = SyncedLyrics(lines: [
            SyncedLyricLine(timeInMs: 0, duration: 1000, text: "A", words: nil),
            SyncedLyricLine(timeInMs: 1000, duration: 0, text: "B", words: nil),
        ], source: "test")

        #expect(lyrics.bridgeLineRanges(offsetMs: 1500) == [
            ["startMs": 1500, "endMs": 2500],
            ["startMs": 2500, "endMs": Int.max],
        ])
        #expect(lyrics.bridgeLineRanges(offsetMs: -500)[0] == ["startMs": -500, "endMs": 500])
        #expect(lyrics.bridgeLineRanges(offsetMs: 0) == lyrics.bridgeLineRanges)
    }

    @Test("Shifted times hold at Int's bounds instead of trapping")
    func shiftedTimesSaturate() {
        #expect(SyncedLyrics.shifted(1000, by: 500) == 1500)
        #expect(SyncedLyrics.shifted(Int.max - 10, by: 500) == Int.max)
        #expect(SyncedLyrics.shifted(Int.min + 10, by: -500) == Int.min)
    }

    @Test("Lyrics bridge posts only when the current line changes")
    func bridgePostsOnlyLineChanges() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            video.paused = false;
            window.startLyricsPoll([
                { startMs: 0, endMs: 500 },
                { startMs: 1000, endMs: 1500 },
                { startMs: 2000, endMs: 2500 }
            ]);
            video.currentTime = 0.5;
            timeoutCalls[timeoutCalls.length - 1].callback();
            video.currentTime = 1.0;
            timeoutCalls[timeoutCalls.length - 1].callback();
            video.currentTime = 1.5;
            timeoutCalls[timeoutCalls.length - 1].callback();
            video.currentTime = 2.0;
            timeoutCalls[timeoutCalls.length - 1].callback();
            video.currentTime = 2.5;
            timeoutCalls[timeoutCalls.length - 1].callback();
            video.currentTime = 3.0;
            timeoutCalls[timeoutCalls.length - 1].callback();
            """,
            in: context
        )

        let messageCount = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; }).length")?.toInt32() ?? -1
        let lineIndexes = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; }).map(function(m) { return String(m.lineIndex); }).join(',')")?.toString()
        let timeValues = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; }).map(function(m) { return String(m.timeMs); }).join(',')")?.toString()
        let lyricsIntervalCount = context.evaluateScript("intervalCalls.filter(function(call) { return call.milliseconds === 250; }).length")?.toInt32() ?? -1

        #expect(messageCount == 6)
        #expect(lineIndexes == "0,-1,1,-1,2,-1")
        #expect(timeValues == "0,500,1000,1500,2000,2500")
        #expect(lyricsIntervalCount == 0)
    }

    @Test("Lyrics bridge schedules short ranges at their next boundary")
    func bridgeSchedulesShortRangesAtBoundary() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            video.paused = false;
            video.currentTime = 1.0;
            window.startLyricsPoll([
                { startMs: 1100, endMs: 1200 }
            ]);
            """,
            in: context
        )

        let lyricsDelay = context.evaluateScript("timeoutCalls[timeoutCalls.length - 1].milliseconds")?.toInt32() ?? -1
        #expect(lyricsDelay == 101)
    }

    @Test("Lyrics bridge allows sub-50ms boundary scheduling while playing")
    func bridgeAllowsSub50msBoundarySchedulingWhilePlaying() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            video.paused = false;
            video.currentTime = 1.09;
            window.startLyricsPoll([
                { startMs: 1100, endMs: 1120 }
            ]);
            """,
            in: context
        )

        let lyricsDelay = context.evaluateScript("timeoutCalls[timeoutCalls.length - 1].milliseconds")?.toInt32() ?? -1
        #expect(lyricsDelay == 11)
    }

    @Test("Lyrics bridge clamps near-boundary scheduling to the minimum interval at playback rate 0")
    func bridgeClampsStalledNearBoundarySchedulingToMinimumInterval() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            video.paused = false;
            video.playbackRate = 0;
            video.currentTime = 1.09;
            window.startLyricsPoll([
                { startMs: 1100, endMs: 1120 }
            ]);
            """,
            in: context
        )

        let lyricsDelay = context.evaluateScript("timeoutCalls[timeoutCalls.length - 1].milliseconds")?.toInt32() ?? -1
        #expect(lyricsDelay == 50)
    }

    @Test("Lyrics bridge stops polling while paused and resumes with playback")
    func bridgeStopsPollingWhilePaused() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            const timeoutCountBeforeStart = timeoutCalls.length;
            video.paused = true;
            video.currentTime = 1.0;
            window.startLyricsPoll([
                { startMs: 1100, endMs: 1200 }
            ]);
            video.currentTime = 1.1;
            videoListeners.seeked();
            const timeoutCountWhilePaused = timeoutCalls.length;
            video.paused = false;
            videoListeners.playing();
            """,
            in: context
        )

        let lineIndexes = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; }).map(function(m) { return String(m.lineIndex); }).join(',')")?.toString()
        let resumedDelay = context.evaluateScript("timeoutCalls[timeoutCalls.length - 1].milliseconds")?.toInt32() ?? -1

        #expect(context.evaluateScript("timeoutCountWhilePaused === timeoutCountBeforeStart")?.toBool() == true)
        #expect(lineIndexes == "-1,0")
        #expect(resumedDelay == 101)
    }

    @Test("Lyrics bridge reschedules when line ranges are replaced")
    func bridgeReschedulesWhenRangesAreReplaced() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            video.paused = false;
            video.currentTime = 0;
            window.startLyricsPoll([
                { startMs: 0, endMs: 10000 }
            ]);
            const firstTimeoutId = timeoutCalls.length;
            video.currentTime = 1.0;
            window.startLyricsPoll([
                { startMs: 1100, endMs: 1200 }
            ]);
            """,
            in: context
        )

        let clearedTimeout = context.evaluateScript("clearedTimeoutIds.indexOf(1) !== -1")?.toBool() ?? false
        let latestDelay = context.evaluateScript("timeoutCalls[timeoutCalls.length - 1].milliseconds")?.toInt32() ?? -1

        #expect(clearedTimeout)
        #expect(latestDelay == 101)
    }

    @Test("Lyrics bridge emits sought short line immediately")
    func bridgeEmitsSoughtShortLineImmediately() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            window.startLyricsPoll([
                { startMs: 1100, endMs: 1200 }
            ]);
            postedMessages = [];
            video.currentTime = 1.1;
            videoListeners.seeked();
            """,
            in: context
        )

        let lineMessages = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; })")
        let count = lineMessages?.forProperty("length")?.toInt32() ?? -1
        let lineIndex = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; })[0].lineIndex")?.toInt32() ?? -1
        let timeMs = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; })[0].timeMs")?.toInt32() ?? -1

        #expect(count == 1)
        #expect(lineIndex == 0)
        #expect(timeMs == 1100)
    }

    @Test("Lyrics bridge does not restart after stop or before start")
    func bridgeDoesNotRestartWhenInactive() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            video.paused = false;
            video.currentTime = 1.1;
            videoListeners.seeked();
            const timeoutCountBeforeStart = timeoutCalls.length;
            window.startLyricsPoll([
                { startMs: 1000, endMs: 2000 }
            ]);
            window.stopLyricsPoll();
            video.currentTime = 1.2;
            videoListeners.seeked();
            """,
            in: context
        )

        let timeoutCountBeforeStart = context.evaluateScript("timeoutCountBeforeStart")?.toInt32() ?? -1
        let finalTimeoutCount = context.evaluateScript("timeoutCalls.length")?.toInt32() ?? -1
        let lineMessageCount = context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'LYRICS_LINE'; }).length")?.toInt32() ?? -1

        #expect(timeoutCountBeforeStart == 0)
        #expect(finalTimeoutCount == 1) // explicit start only; seek after stop adds none
        #expect(lineMessageCount == 1)
    }

    @Test("A polling tick replaces the trailing update instead of adding to it")
    func pollingTickReplacesTrailingUpdate() throws {
        let context = try #require(JSContext())
        try self.evaluate(Self.fixtureScript, in: context)
        try self.evaluate(
            """
            var clock = 0;
            var performance = { timeOrigin: 1000000, now: function() { return clock; } };
            video.paused = false;
            """,
            in: context
        )
        try self.evaluate(SingletonPlayerWebView.observerScript, in: context)

        try self.evaluate(
            """
            clock = 300;
            videoListeners.timeupdate();
            const trailingUpdateId = timeoutCalls.length;
            postedMessages = [];
            clock = 1000;
            intervalCalls.filter(function(call) { return call.milliseconds === 1000; })[0].callback();
            """,
            in: context
        )

        #expect(context.evaluateScript("timeoutCalls[trailingUpdateId - 1].milliseconds")?.toInt32() == 200)
        #expect(context.evaluateScript("clearedTimeoutIds.indexOf(trailingUpdateId) !== -1")?.toBool() == true)
        #expect(
            context.evaluateScript("postedMessages.filter(function(m) { return m.type === 'STATE_UPDATE'; }).length")?
                .toInt32() == 1
        )
    }

    private static var fixtureScript: String {
        """
        var postedMessages = [];
        var intervalCalls = [];
        var timeoutCalls = [];
        var clearedTimeoutIds = [];
        function setInterval(callback, milliseconds) {
            intervalCalls.push({ callback: callback, milliseconds: milliseconds });
            return intervalCalls.length;
        }
        function clearInterval(id) {}
        function setTimeout(callback, milliseconds) {
            timeoutCalls.push({ callback: callback, milliseconds: milliseconds });
            return timeoutCalls.length;
        }
        function clearTimeout(id) { clearedTimeoutIds.push(id); }
        var bridge = {
            postMessage: function(message) { postedMessages.push(message); }
        };
        var window = {
            location: { href: 'https://music.youtube.com/watch?v=abc' },
            webkit: { messageHandlers: { singletonPlayer: bridge } },
            __spectoTargetVolume: 1.0,
            __spectoAutoplayPending: false,
            addEventListener: function() {}
        };
        var localStorage = { getItem: function() { return null; }, setItem: function() {} };
        var videoListeners = {};
        var video = {
            currentTime: 0,
            paused: true,
            ended: false,
            volume: 1.0,
            readyState: 4,
            addEventListener: function(name, handler) { videoListeners[name] = handler; }
        };
        var playerBar = { attributes: {}, childNodes: [], querySelector: function() { return null; } };
        var playerApi = {
            getVideoData: function() { return { video_id: 'abc', title: 'Title', author: 'Artist' }; },
            getPresentingPlayerType: function() { return 1; },
            addEventListener: function() {}
        };
        var ytmusicPlayer = { playerApi: playerApi };
        var moviePlayer = {
            getVideoData: playerApi.getVideoData,
            getPresentingPlayerType: playerApi.getPresentingPlayerType,
            addEventListener: function() {}
        };
        var document = {
            readyState: 'complete',
            body: {},
            querySelector: function(selector) {
                if (selector === '[slot="player-bar"]') return playerBar;
                if (selector === 'video') return video;
                if (selector === 'ytmusic-player') return ytmusicPlayer;
                if (selector === '#progress-bar') return null;
                return null;
            },
            getElementById: function(id) {
                if (id === 'movie_player') return moviePlayer;
                return null;
            },
            querySelectorAll: function() { return []; },
            addEventListener: function(_, handler) { handler(); }
        };
        function MutationObserver(callback) { this.callback = callback; }
        MutationObserver.prototype.observe = function() {};
        MutationObserver.prototype.disconnect = function() {};
        """
    }

    private func evaluate(_ script: String, in context: JSContext) throws {
        context.exception = nil
        _ = context.evaluateScript(script)
        if let exception = context.exception?.toString() {
            Issue.record("JavaScript exception: \(exception)")
            throw TestScriptError.javaScriptException(exception)
        }
    }
}

// MARK: - TestScriptError

private enum TestScriptError: Error {
    case javaScriptException(String)
}
