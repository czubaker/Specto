import Foundation
import WebKit

// MARK: - VideoCaptureError

package enum VideoCaptureError: Error, Equatable {
    /// The watch page or its player never appeared.
    case pageDidNotLoad
    /// YouTube won't play the video, with its reason when it gives one.
    case refused(reason: String?)
    /// A live stream has no end to download to.
    case live
    /// Nothing more arrived for too long.
    case stalled
    /// The web view's process ended, as it does when the system needs its memory.
    case interrupted
    /// The page could not be reached.
    case network(String)
}

// MARK: - VideoCaptureSession

/// Downloads one video by letting YouTube's own player play it, muted, in a web view, and
/// keeping what the player hands to the system's decoder.
///
/// YouTube serves a video's files whole only to its own player, which proves itself with a token
/// the page makes (ADR-0078). So the page is left to fetch, and the fetched picture and sound are
/// copied where the player appends them to its source buffers (`VideoCaptureScript`). The
/// playhead is put at the end of what is buffered again and again, which makes the player fetch
/// many times faster than the video plays.
///
/// The web view must be in a window for its page to play; `webView` is there for the caller to
/// put it into one, out of sight.
@MainActor
package final class VideoCaptureSession: NSObject {
    package struct Request: Sendable {
        package let videoId: String
        /// The picture height asked for; YouTube gives the nearest it has, H.264, up to 1080.
        package let height: Int
        /// An empty folder of this download's own, for the tracks' files.
        package let directory: URL

        package init(videoId: String, height: Int, directory: URL) {
            self.videoId = videoId
            self.height = height
            self.directory = directory
        }
    }

    package struct Progress: Equatable, Sendable {
        /// Seconds of the video that have arrived, picture and sound.
        package let seconds: Double
        /// The video's length in seconds, once known.
        package let duration: Double
        package let byteCount: Int64
        /// The picture's height as it arrives.
        package let height: Int
        /// An advertisement is playing before the video.
        package let isWaitingForAd: Bool

        package var fraction: Double {
            self.duration > 0 ? min(1, self.seconds / self.duration) : 0
        }
    }

    /// What the page said about the video, for whoever lists the download.
    package struct Result: Sendable {
        package let media: CapturedMedia
        package let title: String?
        package let author: String?
        package let duration: Double
    }

    private struct PageState: Decodable {
        let ready: Bool
        let videoId: String?
        let status: String?
        let reason: String?
        let length: Double
        let live: Bool
        let title: String?
        let author: String?
        let ad: Bool
        let ended: Bool
        let time: Double
        let duration: Double
        let end: Double
        let paused: Bool
        let height: Int
    }

    private enum Message: Sendable {
        case buffer(id: Int, mimeType: String)
        case data(id: Int, base64: String)
        case abort(id: Int)
        case sync(CheckedContinuation<Void, Never>)
    }

    private final class Relay: NSObject, WKScriptMessageHandler {
        var onMessage: (@MainActor ([String: Any]) -> Void)?

        func userContentController(_: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let body = message.body as? [String: Any] else { return }
            self.onMessage?(body)
        }
    }

    package let webView: WKWebView
    package var onProgress: (@MainActor (Progress) -> Void)?
    /// Whether the page may be standing still for a reason that is not the download's: the app
    /// is off screen, where WebKit pauses a page's video. While it says so, no patience runs
    /// out, and the download goes on from where it was when the app is back.
    package var isOnHold: (@MainActor () -> Bool)?

    private let request: Request
    private let assembler: MediaCaptureAssembler
    private let relay = Relay()
    private let messages: AsyncStream<Message>.Continuation
    private let consumer: Task<Void, Never>
    private var navigationFailure: VideoCaptureError?
    private var isStopped = false

    private static let pollInterval: Duration = .milliseconds(250)
    /// The same once a download on hold (`isOnHold`) has brought nothing for `heldPollsAtPace`
    /// polls, 5 seconds. Until then it keeps its pace: the video may go on arriving for a while.
    private static let holdInterval: Duration = .seconds(2)
    private static let heldPollsAtPace = 20
    /// Polls the page may take to show its player: 45 seconds.
    private static let loadPatience = 180
    /// Polls without a new byte before a download gives up: 60 seconds.
    private static let stallPatience = 240
    /// Polls an advertisement may take before the video: 5 minutes. Nothing of the video
    /// arrives while one plays, so the patience for a stall does not run then.
    private static let adPatience = 1200
    /// How far the length the player has may be from the video's own, in seconds and as a share
    /// of the video: an advertisement plays in the same player, with a length of its own.
    private static let lengthTolerance = (seconds: 3.0, share: 0.02)

    /// - Parameter configuration: the web view's configuration, with the data store (and so the
    ///   account) the page loads in. The session adds its script and message handler to it.
    package init(request: Request, configuration: WKWebViewConfiguration) {
        self.request = request
        let assembler = MediaCaptureAssembler(directory: request.directory)
        self.assembler = assembler

        let (stream, continuation) = AsyncStream<Message>.makeStream()
        self.messages = continuation
        // One consumer, so the pieces reach the assembler in the order the page appended them,
        // and the decoding and writing stay off the main thread.
        self.consumer = Task.detached(priority: .userInitiated) {
            for await message in stream {
                switch message {
                case let .buffer(id, mimeType):
                    await assembler.addBuffer(id: id, mimeType: mimeType)
                case let .data(id, base64):
                    if let data = Data(base64Encoded: base64) {
                        await assembler.append(id: id, data: data)
                    }
                case let .abort(id):
                    await assembler.abort(id: id)
                case let .sync(continuation):
                    continuation.resume()
                }
            }
        }

        configuration.mediaTypesRequiringUserActionForPlayback = []
        #if os(iOS)
            configuration.allowsInlineMediaPlayback = true
            configuration.allowsPictureInPictureMediaPlayback = false
        #endif
        configuration.allowsAirPlayForMediaPlayback = false
        configuration.userContentController.addUserScript(WKUserScript(
            source: VideoCaptureScript.source(height: request.height),
            injectionTime: .atDocumentStart,
            forMainFrameOnly: true
        ))
        configuration.userContentController.add(self.relay, name: VideoCaptureScript.messageHandler)
        // Wide enough that the player, left to choose, would not go below the height asked for.
        self.webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 1280, height: 720), configuration: configuration)
        super.init()
        self.webView.navigationDelegate = self
        self.relay.onMessage = { [weak self] body in self?.receive(body) }
    }

    /// Loads the video's page and returns once the whole video has arrived.
    ///
    /// Cancelling the task stops the download and removes what was written.
    package func run() async throws -> Result {
        guard let url = URL(string: "https://www.youtube.com/watch?v=\(self.request.videoId)") else {
            throw VideoCaptureError.pageDidNotLoad
        }
        self.webView.load(URLRequest(url: url))
        do {
            let result = try await self.capture()
            self.stop()
            return result
        } catch {
            self.stop()
            await self.assembler.discard()
            throw error
        }
    }

    /// Ends the page. `run` calls it; calling it from outside ends a download early.
    package func stop() {
        guard !self.isStopped else { return }
        self.isStopped = true
        self.webView.stopLoading()
        self.webView.navigationDelegate = nil
        self.webView.configuration.userContentController.removeScriptMessageHandler(forName: VideoCaptureScript.messageHandler)
        self.webView.loadHTMLString("", baseURL: nil)
        self.webView.removeFromSuperview()
        self.messages.finish()
    }

    // MARK: Capturing

    private func capture() async throws -> Result {
        var pollsWithoutPlayer = 0
        var pollsWithoutBytes = 0
        var pollsOfAd = 0
        var lastByteCount: Int64 = 0
        var heldPolls = 0

        while true {
            try await Task.sleep(for: heldPolls > Self.heldPollsAtPace ? Self.holdInterval : Self.pollInterval)
            if let navigationFailure {
                throw navigationFailure
            }
            if let failure = await self.assembler.failure {
                throw failure
            }

            let isOnHold = self.isOnHold?() ?? false
            heldPolls = isOnHold ? heldPolls + 1 : 0
            if isOnHold {
                pollsWithoutPlayer = 0
                pollsWithoutBytes = 0
                pollsOfAd = 0
            }
            guard let state = await self.step(), state.ready || state.status != nil else {
                pollsWithoutPlayer += isOnHold ? 0 : 1
                if pollsWithoutPlayer > Self.loadPatience {
                    throw VideoCaptureError.pageDidNotLoad
                }
                continue
            }
            // In a row: a page that answers now and then is a page that loaded.
            pollsWithoutPlayer = 0
            if let status = state.status, status != "OK" {
                throw VideoCaptureError.refused(reason: state.reason)
            }
            if state.live {
                throw VideoCaptureError.live
            }

            var coverage = await self.assembler.coverage()
            let duration = state.length > 0 ? state.length : state.duration
            self.onProgress?(Progress(
                seconds: coverage.seconds,
                duration: duration,
                byteCount: coverage.byteCount,
                height: coverage.height,
                isWaitingForAd: state.ad
            ))

            // The page's player has the video to its end: once everything it appended has
            // been written, so has the download.
            // The length is the video's own only when it is the one its page gives for it: just
            // after an advertisement the player can still have the advertisement's.
            let lengthTolerance = max(Self.lengthTolerance.seconds, state.length * Self.lengthTolerance.share)
            let isOwnLength = state.length <= 0 || abs(state.duration - state.length) <= lengthTolerance
            let isPageDone = !state.ad && state.videoId == self.request.videoId && state.duration > 0 && isOwnLength
                && (state.ended || state.end >= state.duration - 0.3)
            if isPageDone {
                await self.drain()
                coverage = await self.assembler.coverage()
                if await self.assembler.reaches(duration: state.duration) {
                    let media = try await self.assembler.finish(duration: state.duration)
                    return Result(media: media, title: state.title, author: state.author, duration: state.duration)
                }
            }

            if state.ad, !isOnHold {
                pollsOfAd += 1
                pollsWithoutBytes = 0
                if pollsOfAd > Self.adPatience {
                    throw VideoCaptureError.stalled
                }
            } else if coverage.byteCount == lastByteCount {
                pollsWithoutBytes += isOnHold ? 0 : 1
                if pollsWithoutBytes > Self.stallPatience {
                    throw isPageDone ? MediaCaptureError.incomplete : VideoCaptureError.stalled
                }
            } else {
                pollsWithoutBytes = 0
                lastByteCount = coverage.byteCount
                heldPolls = 0
            }
        }
    }

    private func step() async -> PageState? {
        guard let text = try? await self.webView.callAsyncJavaScript(VideoCaptureScript.step, contentWorld: .page) as? String else {
            return nil
        }
        return try? JSONDecoder().decode(PageState.self, from: Data(text.utf8))
    }

    /// Returns once everything the page has posted so far is written.
    private func drain() async {
        await withCheckedContinuation { continuation in
            if case .terminated = self.messages.yield(.sync(continuation)) {
                continuation.resume()
            }
        }
    }

    private func receive(_ body: [String: Any]) {
        guard let kind = body["t"] as? String else { return }
        let id = body["id"] as? Int ?? 0
        switch kind {
        case "buffer":
            self.messages.yield(.buffer(id: id, mimeType: body["mime"] as? String ?? ""))
        case "data":
            if let base64 = body["d"] as? String {
                self.messages.yield(.data(id: id, base64: base64))
            }
        case "abort":
            self.messages.yield(.abort(id: id))
        default:
            break
        }
    }
}

// MARK: WKNavigationDelegate

extension VideoCaptureSession: WKNavigationDelegate {
    package func webView(_: WKWebView, didFailProvisionalNavigation _: WKNavigation?, withError error: Error) {
        self.navigationFailure = .network(error.localizedDescription)
    }

    package func webView(_: WKWebView, didFail _: WKNavigation?, withError error: Error) {
        // The page moving on by itself cancels the load before it; that is not a failure.
        guard (error as NSError).code != NSURLErrorCancelled else { return }
        self.navigationFailure = .network(error.localizedDescription)
    }

    package func webViewWebContentProcessDidTerminate(_: WKWebView) {
        self.navigationFailure = .interrupted
    }
}
