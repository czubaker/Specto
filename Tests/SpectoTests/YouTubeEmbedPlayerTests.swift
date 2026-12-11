import Foundation
import Testing
import WebKit
@testable import Specto

/// The Lighter Video Player (ADR-0075): YouTube's embed page as the hidden
/// video document, with the watch page as the fallback for refused videos.
@Suite("Lighter Video Player", .serialized)
@MainActor
struct YouTubeEmbedPlayerTests {
    private let videoId = "aqz-KE-bpKQ"

    private func queryItems(of url: URL?) throws -> [String: String] {
        let components = try #require(url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) })
        var items: [String: String] = [:]
        for item in components.queryItems ?? [] {
            items[item.name] = item.value
        }
        return items
    }

    /// A document generation whose embed document for `videoId` committed.
    private func committedEmbed(_ videoId: String) throws -> (WebPlaybackDocumentGeneration, UInt64) {
        var documentGeneration = WebPlaybackDocumentGeneration()
        let generation = documentGeneration.beginNavigation()
        let started = documentGeneration.startNavigation(generation)
        #expect(started)
        let url = try #require(YouTubeEmbedPlayer.embedURL(videoId: videoId, documentGeneration: generation))
        let recordedResponse = documentGeneration.recordSuccessfulPlaybackResponse(url: url, host: "www.youtube.com", videoID: videoId)
        #expect(recordedResponse)
        let committed = documentGeneration.commitNavigation(generation, expectedVideoID: videoId)
        #expect(committed)
        return (documentGeneration, generation)
    }

    /// A document generation whose embed document is still loading.
    private func inFlightEmbed() -> (WebPlaybackDocumentGeneration, UInt64) {
        var documentGeneration = WebPlaybackDocumentGeneration()
        let generation = documentGeneration.beginNavigation()
        documentGeneration.startNavigation(generation)
        return (documentGeneration, generation)
    }

    // MARK: URL builder

    @Test("The embed URL asks for the bare player and carries the video and document generation")
    func embedURLParameters() throws {
        let url = try #require(YouTubeEmbedPlayer.embedURL(videoId: self.videoId, documentGeneration: 42))

        #expect(url.scheme == "https")
        #expect(url.host == "www.youtube.com")
        #expect(url.path == "/embed/\(self.videoId)")
        #expect(try self.queryItems(of: url) == [
            "autoplay": "1",
            "enablejsapi": "1",
            "playsinline": "1",
            "controls": "0",
            "rel": "0",
            "iv_load_policy": "3",
            "disablekb": "1",
            "fs": "0",
            // The shared ad detection reads the content video from `v`.
            "v": self.videoId,
            "spectoDocumentGeneration": "42",
        ])
        #expect(url.fragment == "spectoDocumentGeneration=42")
        #expect(WebPlaybackDocumentGeneration.generation(from: url) == 42)
        #expect(YouTubeEmbedPlayer.isEmbedURL(url))
    }

    @Test("A resume position becomes whole seconds of start; none below one second")
    func embedURLStart() throws {
        let resumed = YouTubeEmbedPlayer.embedURL(videoId: self.videoId, documentGeneration: 1, start: 90.7)
        #expect(try self.queryItems(of: resumed)["start"] == "90")

        for start in [nil, 0, 0.5, -3, .nan, .infinity] as [Double?] {
            let url = YouTubeEmbedPlayer.embedURL(videoId: self.videoId, documentGeneration: 1, start: start)
            #expect(try self.queryItems(of: url)["start"] == nil)
        }
    }

    @Test("Only YouTube video IDs build an embed URL")
    func embedURLRejectsInvalidIDs() {
        for invalid in ["", "a/b", "../x", "a?b", "a#b", "a b", "vidéo", "a%2Fb", "a\u{0}b"] {
            #expect(YouTubeEmbedPlayer.embedURL(videoId: invalid, documentGeneration: 1) == nil)
        }
        #expect(YouTubeEmbedPlayer.embedURL(videoId: "dQw4w9WgXcQ", documentGeneration: 1) != nil)
        #expect(YouTubeEmbedPlayer.embedURL(videoId: "-_-_-_-_-_-", documentGeneration: 1) != nil)
    }

    @Test("The embed request names Specto as its Referer")
    func embedRequestReferer() throws {
        let url = try #require(YouTubeEmbedPlayer.embedURL(videoId: self.videoId, documentGeneration: 3))
        let request = YouTubeEmbedPlayer.request(for: url)

        #expect(request.url == url)
        #expect(request.value(forHTTPHeaderField: "Referer") == "https://com.czubaker.specto/")
    }

    @Test("A load that returns to the embed after another page gets Specto's Referer back")
    func continuationKeepsReferer() throws {
        let embedURL = try #require(YouTubeEmbedPlayer.embedURL(videoId: self.videoId, documentGeneration: 4))
        var fromConsent = URLRequest(url: embedURL)
        fromConsent.setValue("https://consent.youtube.com/", forHTTPHeaderField: "Referer")
        let continued = YouTubeEmbedPlayer.withSpectoRefererIfEmbed(fromConsent)
        #expect(continued.url == embedURL)
        #expect(continued.value(forHTTPHeaderField: "Referer") == YouTubeEmbedPlayer.referer)

        var watchPage = try URLRequest(url: #require(YouTubeWatchWebView.watchURL(videoId: self.videoId, documentGeneration: 4)))
        watchPage.setValue("https://consent.youtube.com/", forHTTPHeaderField: "Referer")
        #expect(YouTubeEmbedPlayer.withSpectoRefererIfEmbed(watchPage).value(forHTTPHeaderField: "Referer") == "https://consent.youtube.com/")
    }

    @Test("Only https embed pages on www.youtube.com count as embeds")
    func embedURLRecognition() throws {
        #expect(try YouTubeEmbedPlayer.isEmbedURL(#require(URL(string: "https://www.youtube.com/embed/abc"))))
        #expect(try !YouTubeEmbedPlayer.isEmbedURL(#require(URL(string: "https://www.youtube.com/watch?v=abc"))))
        #expect(try !YouTubeEmbedPlayer.isEmbedURL(#require(URL(string: "http://www.youtube.com/embed/abc"))))
        #expect(try !YouTubeEmbedPlayer.isEmbedURL(#require(URL(string: "https://music.youtube.com/embed/abc"))))
        #expect(!YouTubeEmbedPlayer.isEmbedURL(nil))
    }

    // MARK: Refusal parsing

    @Test("A refusal from the page config keeps its status and reason")
    func refusalFromPreview() throws {
        let refusal = try #require(YouTubeEmbedRefusal(body: [
            "type": "EMBED_ERROR",
            "source": "preview",
            "status": "UNPLAYABLE",
            "reason": "Playback on other websites has been disabled by the video owner",
            "documentGeneration": 7,
        ]))

        #expect(refusal.source == "preview")
        #expect(refusal.status == "UNPLAYABLE")
        #expect(refusal.reason == "Playback on other websites has been disabled by the video owner")
        #expect(refusal.code == nil)
        #expect(refusal.logDescription == "preview: UNPLAYABLE, Playback on other websites has been disabled by the video owner")
    }

    @Test("A player error with only a code still counts as a refusal")
    func refusalFromPlayerError() throws {
        let refusal = try #require(YouTubeEmbedRefusal(body: [
            "type": "EMBED_ERROR",
            "source": "onError",
            "status": "PLAYER_ERROR",
            "code": NSNumber(value: 150),
            "reason": "",
        ]))

        #expect(refusal.status == "PLAYER_ERROR")
        #expect(refusal.code == 150)
        #expect(refusal.logDescription == "onError: PLAYER_ERROR, code 150")
    }

    @Test("Messages that don't report a refusal are ignored")
    func nonRefusalsAreIgnored() {
        let notRefusals: [[String: Any]] = [
            ["type": "EMBED_ERROR", "status": "OK"],
            ["type": "EMBED_ERROR", "status": "ok"],
            ["type": "EMBED_ERROR", "status": "  "],
            ["type": "EMBED_ERROR"],
            ["type": "EMBED_ERROR", "status": 3],
            ["type": "STATE_UPDATE", "status": "UNPLAYABLE"],
            ["status": "UNPLAYABLE"],
        ]
        for body in notRefusals {
            #expect(YouTubeEmbedRefusal(body: body) == nil)
        }
    }

    @Test("Refusal fields are bounded and typed")
    func refusalFieldsAreSanitized() throws {
        let refusal = try #require(YouTubeEmbedRefusal(body: [
            "type": "EMBED_ERROR",
            "status": "ERROR",
            "reason": String(repeating: "x", count: 1000),
            "code": true,
        ]))

        #expect(refusal.source == "page")
        #expect(refusal.reason.count == 300)
        #expect(refusal.code == nil)
        #expect(try #require(YouTubeEmbedRefusal(body: ["type": "EMBED_ERROR", "status": "ERROR", "code": 2.5])).code == nil)
    }

    // MARK: Fallback decision

    @Test("A video plays as an embed only with the setting on and until the embed refuses it")
    func embedChoice() {
        var session = YouTubeEmbedSession()

        #expect(!session.usesEmbed(for: self.videoId, isEnabled: false))
        #expect(session.usesEmbed(for: self.videoId, isEnabled: true))

        session.recordRefusal(videoId: self.videoId)
        #expect(!session.usesEmbed(for: self.videoId, isEnabled: true))
        #expect(session.usesEmbed(for: "jNQXAC9IVRw", isEnabled: true))
        #expect(session.refusedVideoIDs == [self.videoId])
    }

    @Test("A refusal from the current video's embed falls back, committed or still loading")
    func refusalFallsBackFromActiveOrLoadingEmbed() throws {
        let (committed, committedGeneration) = try self.committedEmbed(self.videoId)
        var session = YouTubeEmbedSession()
        session.beginLoad(generation: committedGeneration, videoId: self.videoId, asEmbed: true)
        #expect(session.shouldFallBack(
            afterRefusalFrom: committedGeneration,
            currentVideoId: self.videoId,
            documentGeneration: committed
        ))

        let (loading, loadingGeneration) = self.inFlightEmbed()
        session.beginLoad(generation: loadingGeneration, videoId: self.videoId, asEmbed: true)
        #expect(session.shouldFallBack(
            afterRefusalFrom: loadingGeneration,
            currentVideoId: self.videoId,
            documentGeneration: loading
        ))
    }

    @Test("Refusals from another document, video or page don't fall back")
    func refusalIgnoredOutsideTheCurrentEmbed() throws {
        let (documentGeneration, generation) = try self.committedEmbed(self.videoId)
        var session = YouTubeEmbedSession()
        session.beginLoad(generation: generation, videoId: self.videoId, asEmbed: true)

        // An older document.
        #expect(!session.shouldFallBack(
            afterRefusalFrom: generation - 1,
            currentVideoId: self.videoId,
            documentGeneration: documentGeneration
        ))
        // Another video is current now.
        #expect(!session.shouldFallBack(
            afterRefusalFrom: generation,
            currentVideoId: "jNQXAC9IVRw",
            documentGeneration: documentGeneration
        ))
        #expect(!session.shouldFallBack(
            afterRefusalFrom: generation,
            currentVideoId: nil,
            documentGeneration: documentGeneration
        ))
        // A newer load is reserved, so the embed is no longer the active document.
        var superseded = documentGeneration
        _ = superseded.beginNavigation()
        #expect(!session.shouldFallBack(
            afterRefusalFrom: generation,
            currentVideoId: self.videoId,
            documentGeneration: superseded
        ))

        // The same video on the watch page has nothing to fall back to.
        var watchPage = YouTubeEmbedSession()
        watchPage.beginLoad(generation: generation, videoId: self.videoId, asEmbed: false)
        #expect(!watchPage.shouldFallBack(
            afterRefusalFrom: generation,
            currentVideoId: self.videoId,
            documentGeneration: documentGeneration
        ))

        // A refused video falls back once.
        session.recordRefusal(videoId: self.videoId)
        #expect(!session.shouldFallBack(
            afterRefusalFrom: generation,
            currentVideoId: self.videoId,
            documentGeneration: documentGeneration
        ))
    }

    @Test("A fallback resumes at the load's start before the embed had media, then where the content got to")
    func fallbackResumePosition() {
        var session = YouTubeEmbedSession()
        session.beginLoad(generation: 3, videoId: self.videoId, asEmbed: true)
        // Refused before it played: the start the load asked for.
        #expect(session.fallbackResumePosition(loadStart: 42, contentPosition: 600) == 42)
        #expect(session.fallbackResumePosition(loadStart: nil, contentPosition: 600) == nil)

        // Media from another document doesn't count.
        session.noteReadyMedia(generation: 2)
        #expect(session.fallbackResumePosition(loadStart: 42, contentPosition: 600) == 42)

        // A player error mid-video: keep the person's place.
        session.noteReadyMedia(generation: 3)
        #expect(session.fallbackResumePosition(loadStart: 42, contentPosition: 600) == 600)
        #expect(session.fallbackResumePosition(loadStart: 42, contentPosition: nil) == 42)

        // A new load starts over.
        session.beginLoad(generation: 4, videoId: self.videoId, asEmbed: true)
        #expect(session.fallbackResumePosition(loadStart: nil, contentPosition: 600) == nil)
    }

    @Test("The watchdog falls back only from an active embed that never had media")
    func watchdogDecision() throws {
        let (documentGeneration, generation) = try self.committedEmbed(self.videoId)
        var session = YouTubeEmbedSession()
        session.beginLoad(generation: generation, videoId: self.videoId, asEmbed: true)
        #expect(session.shouldFallBackAtWatchdog(
            generation: generation,
            currentVideoId: self.videoId,
            documentGeneration: documentGeneration
        ))

        // Media from an older document doesn't count.
        session.noteReadyMedia(generation: generation - 1)
        #expect(session.shouldFallBackAtWatchdog(
            generation: generation,
            currentVideoId: self.videoId,
            documentGeneration: documentGeneration
        ))

        session.noteReadyMedia(generation: generation)
        #expect(!session.shouldFallBackAtWatchdog(
            generation: generation,
            currentVideoId: self.videoId,
            documentGeneration: documentGeneration
        ))

        // An embed still loading after the watchdog's delay is left to load.
        let (loading, loadingGeneration) = self.inFlightEmbed()
        var loadingSession = YouTubeEmbedSession()
        loadingSession.beginLoad(generation: loadingGeneration, videoId: self.videoId, asEmbed: true)
        #expect(!loadingSession.shouldFallBackAtWatchdog(
            generation: loadingGeneration,
            currentVideoId: self.videoId,
            documentGeneration: loading
        ))
    }

    @Test("The video web view loads the embed, then the watch page once the embed refuses")
    func webViewFallsBackToWatchPage() throws {
        let watch = YouTubeWatchWebView.makeTestInstance()
        defer {
            watch.embedWatchdog?.cancel()
        }

        let off = try #require(watch.beginPlaybackPage(
            videoId: self.videoId,
            generation: 0,
            start: nil,
            lighterPlayerEnabled: false
        ))
        #expect(!off.isEmbed)
        #expect(off.url.path == "/watch")
        #expect(off.request.value(forHTTPHeaderField: "Referer") == nil)
        #expect(watch.embedWatchdog == nil)

        let embed = try #require(watch.beginPlaybackPage(
            videoId: self.videoId,
            generation: 0,
            start: nil,
            lighterPlayerEnabled: true
        ))
        #expect(embed.isEmbed)
        #expect(embed.url.path == "/embed/\(self.videoId)")
        #expect(embed.request.value(forHTTPHeaderField: "Referer") == YouTubeEmbedPlayer.referer)
        #expect(watch.embedWatchdog != nil)

        // A refusal for a video that isn't current is ignored.
        watch.currentVideoId = "jNQXAC9IVRw"
        watch.fallBackToWatchPage(fromEmbed: 0, refusal: .watchdog)
        #expect(watch.embedSession.refusedVideoIDs.isEmpty)

        watch.currentVideoId = self.videoId
        watch.fallBackToWatchPage(fromEmbed: 0, refusal: .watchdog)
        #expect(watch.embedSession.refusedVideoIDs == [self.videoId])

        let again = try #require(watch.beginPlaybackPage(
            videoId: self.videoId,
            generation: 1,
            start: nil,
            lighterPlayerEnabled: true
        ))
        #expect(!again.isEmbed)
        #expect(again.url.path == "/watch")
    }

    // MARK: Bridge

    @Test("Refusals are taken from the video web view's committed or loading document only")
    func refusalBridgeGate() throws {
        let webView = NSObject()
        let (committed, committedGeneration) = try self.committedEmbed(self.videoId)
        let (loading, loadingGeneration) = self.inFlightEmbed()

        func accepted(
            _ raw: Any?,
            source: AnyObject? = webView,
            in documentGeneration: WebPlaybackDocumentGeneration
        ) -> UInt64? {
            YouTubeWatchWebView.embedRefusalGeneration(
                rawDocumentGeneration: raw,
                sourceWebView: source,
                currentWebView: webView,
                documentGeneration: documentGeneration
            )
        }

        #expect(accepted(NSNumber(value: committedGeneration), in: committed) == committedGeneration)
        #expect(accepted(NSNumber(value: loadingGeneration), in: loading) == loadingGeneration)
        #expect(accepted(NSNumber(value: committedGeneration + 5), in: committed) == nil)
        #expect(accepted(NSNumber(value: committedGeneration), source: NSObject(), in: committed) == nil)
        #expect(accepted(NSNumber(value: committedGeneration), source: nil, in: committed) == nil)
        #expect(accepted("not a generation", in: committed) == nil)
        #expect(accepted(nil, in: committed) == nil)
        // The source check every bridge message passes first.
        #expect(YouTubeWatchWebView.acceptsBridgeSource(isMainFrame: true, sourceScheme: "https", sourceHost: "www.youtube.com"))
        #expect(!YouTubeWatchWebView.acceptsBridgeSource(isMainFrame: false, sourceScheme: "https", sourceHost: "www.youtube.com"))
        #expect(!YouTubeWatchWebView.acceptsBridgeSource(isMainFrame: true, sourceScheme: "https", sourceHost: "evil.example"))
    }

    @Test("The refusal script runs only on embed pages and reports through the bridge")
    func refusalScript() {
        let script = YouTubeEmbedPlayer.refusalScript

        #expect(script.contains("location.pathname.indexOf('/embed/') !== 0"))
        #expect(script.contains("payload.type = 'EMBED_ERROR'"))
        #expect(script.contains("window.__spectoDocumentGeneration"))
        #expect(script.contains("embedded_player_response"))
        #expect(script.contains("previewPlayabilityStatus"))
        #expect(script.contains("'onError'"))
    }

    @Test("Every video document gets the refusal script")
    func refusalScriptIsInstalled() {
        let watch = YouTubeWatchWebView.makeTestInstance()
        let controller = WKUserContentController()
        watch.installUserScripts(on: controller, targetVolume: 0, documentGeneration: 1)

        #expect(controller.userScripts.contains { $0.source == YouTubeEmbedPlayer.refusalScript })
    }

    // MARK: Generation gate

    @Test("The playback gate accepts the embed page for the expected video on www.youtube.com")
    func generationGateAcceptsEmbed() throws {
        let embed = try #require(YouTubeEmbedPlayer.embedURL(videoId: self.videoId, documentGeneration: 9))

        #expect(WebPlaybackDocumentGeneration.isExpectedPlaybackURL(embed, host: "www.youtube.com", videoID: self.videoId))
        #expect(!WebPlaybackDocumentGeneration.isExpectedPlaybackURL(embed, host: "www.youtube.com", videoID: "jNQXAC9IVRw"))
        #expect(try !WebPlaybackDocumentGeneration.isExpectedPlaybackURL(
            #require(URL(string: "https://music.youtube.com/embed/\(self.videoId)")),
            host: "music.youtube.com",
            videoID: self.videoId
        ))
        #expect(try !WebPlaybackDocumentGeneration.isExpectedPlaybackURL(
            #require(URL(string: "https://www.youtube.com/embed/\(self.videoId)/extra")),
            host: "www.youtube.com",
            videoID: self.videoId
        ))
        #expect(try !WebPlaybackDocumentGeneration.isExpectedPlaybackURL(
            #require(URL(string: "http://www.youtube.com/embed/\(self.videoId)")),
            host: "www.youtube.com",
            videoID: self.videoId
        ))
        // The watch page is still accepted as before.
        #expect(try WebPlaybackDocumentGeneration.isExpectedPlaybackURL(
            #require(YouTubeWatchWebView.watchURL(videoId: self.videoId, documentGeneration: 9)),
            host: "www.youtube.com",
            videoID: self.videoId
        ))
    }

    @Test("An embed page's response is accepted and commits its document")
    func generationGateCommitsEmbed() throws {
        var documentGeneration = WebPlaybackDocumentGeneration()
        let generation = documentGeneration.beginNavigation()
        documentGeneration.startNavigation(generation)
        let url = try #require(YouTubeEmbedPlayer.embedURL(videoId: self.videoId, documentGeneration: generation))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: nil))

        #expect(YouTubeWatchWebView.acceptsMainFrameResponse(
            response,
            expectedVideoID: self.videoId,
            documentGeneration: documentGeneration
        ))
        #expect(!YouTubeWatchWebView.acceptsMainFrameResponse(
            response,
            expectedVideoID: "jNQXAC9IVRw",
            documentGeneration: documentGeneration
        ))
        let recordedResponse = documentGeneration.recordSuccessfulPlaybackResponse(url: url, host: "www.youtube.com", videoID: self.videoId)
        #expect(recordedResponse)
        let committed = documentGeneration.commitNavigation(generation, expectedVideoID: self.videoId)
        #expect(committed)
        #expect(documentGeneration.accepts(generation: generation))
    }

    // MARK: Setting

    @Test("The Lighter Video Player is off unless turned on")
    func settingDefaultsOff() throws {
        let suiteName = "YouTubeEmbedPlayerTests.\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        #expect(SettingsManager.loadYouTubeLighterPlayerEnabled(from: defaults) == false)
        defaults.set(true, forKey: SettingsManager.Keys.youtubeLighterPlayer)
        #expect(SettingsManager.loadYouTubeLighterPlayerEnabled(from: defaults) == true)
    }
}
