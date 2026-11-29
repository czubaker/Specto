import Testing
@testable import Specto

@Suite("YouTube interstitial script contracts", .tags(.service))
@MainActor
struct YouTubeInterstitialScriptContractTests {
    @Test("Reveal matches the blackout and extraction contracts")
    func interstitialRevealContract() {
        let reveal = YouTubeWatchWebView.revealInterstitialScript
        let blackout = YouTubeWatchWebView.blackoutScript
        let extraction = YouTubeWatchWebView.extractionScript

        #expect(blackout.contains("style.id = 'specto-yt-blackout'"))
        #expect(extraction.contains("const styleId = 'specto-yt-video-style'"))
        #expect(extraction.contains("window.__spectoStopYTExtraction = stopExtraction"))
        #expect(reveal.contains("typeof window.__spectoStopYTExtraction === 'function'"))
        #expect(reveal.contains("'specto-yt-blackout', 'specto-yt-video-style'"))
    }
}
