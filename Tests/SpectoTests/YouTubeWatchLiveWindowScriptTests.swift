import Testing
@testable import Specto

/// On the Mac, the pieces of the watch page's scripts that read a live stream's window are the
/// scripts' own text: the media element's seekable range. iPhone and iPad have other pieces
/// behind `#if os(iOS)`; an edit meant for them must not change these.
@Suite("YouTube watch live window script", .tags(.service))
@MainActor
struct YouTubeWatchLiveWindowScriptTests {
    @Test("The Mac's pieces are the media element's range")
    func macPieces() {
        #expect(YouTubeWatchWebView.liveWindowFromPlayerScript.isEmpty)
        #expect(YouTubeWatchWebView.firstSeekableScript == "video.seekable.start(0)")
        #expect(YouTubeWatchWebView.lastSeekableScript == "video.seekable.end(video.seekable.length - 1)")
    }

    @Test("The Mac's scripts read the window from the media element")
    func macScripts() {
        let observer = YouTubeWatchWebView.observerScript
        #expect(observer.contains("const firstSeekable = video.seekable.start(0);"))
        #expect(observer.contains("const lastSeekable = video.seekable.end(video.seekable.length - 1);"))
        #expect(!observer.contains("getProgressState"))
        #expect(!observer.contains("__spectoLiveWindowEnd"))

        let seek = YouTubeWatchWebView.seekWithRecoveryScript(
            documentGeneration: 1,
            target: 42,
            videoIdLiteral: "'content'",
            attemptID: 1
        )
        #expect(seek.contains("? video.seekable.start(0) : 0;"))
    }
}
