import Foundation
import Observation
import UIKit
import WebKit

// MARK: - VideoDownloads

/// The videos kept on the device to watch without a connection (ADR-0086).
///
/// A download is made by YouTube's own player in a web view nobody sees
/// (`VideoCaptureSession`), one video at a time, and ends as an MP4 file that Specto's own
/// player opens (`MobilePlaybackController`). The page plays in the store the app's web player
/// uses, so a signed-in viewer downloads as themselves: without ads where the account has none,
/// and with the videos only the account may watch.
///
/// A web view's page stops when the app leaves the screen, so a download goes on only while
/// Specto is open; the screen is kept awake for it. One that the app's end cut off starts again
/// at the next launch.
@MainActor
@Observable
final class VideoDownloads {
    static let shared = VideoDownloads()

    /// Every video asked for, the newest first.
    private(set) var videos: [DownloadedVideo]
    /// The video being downloaded now.
    private(set) var activeVideoId: String?
    /// How much of it has arrived, 0 to 1.
    private(set) var progress: Double = 0
    /// Goes up when a video's picture has been saved, for a row that drew without it.
    private(set) var thumbnailRevision = 0
    /// The last download could not reach YouTube at all, and the ones that wait are waiting
    /// for a connection: until the app is opened again or the viewer asks.
    private(set) var isWaitingForConnection = false

    @ObservationIgnored private var library: DownloadLibrary
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var session: VideoCaptureSession?
    @ObservationIgnored private var webKit: WebKitManager?
    @ObservationIgnored private var auth: AuthService?
    @ObservationIgnored private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    @ObservationIgnored private var backgroundObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var foregroundObserver: (any NSObjectProtocol)?

    /// Less free room than this, and no download starts: 200 MB.
    private static let leastFreeBytes: Int64 = 200_000_000
    /// What has to stay free beside a finished file: 50 MB.
    private static let spareBytes: Int64 = 50_000_000
    private static let positionsKey = "downloads.resumePositions"
    @ObservationIgnored private let logger = DiagnosticsLogger.player

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        self.library = DownloadLibrary(root: support.appendingPathComponent("Specto/Downloads", isDirectory: true))
        self.videos = self.library.videos
    }

    /// Gives the downloads what they need to load a page, and starts the ones that wait.
    func start(webKit: WebKitManager, auth: AuthService) {
        self.webKit = webKit
        self.auth = auth
        if self.backgroundObserver == nil {
            self.backgroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.didEnterBackgroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.askForBackgroundTime() }
            }
        }
        if self.foregroundObserver == nil {
            // Back on screen, perhaps with a connection again.
            self.foregroundObserver = NotificationCenter.default.addObserver(
                forName: UIApplication.willEnterForegroundNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in self?.startNext() }
            }
        }
        self.startNext()
    }

    // MARK: Reading

    func video(_ videoId: String) -> DownloadedVideo? {
        self.videos.first { $0.videoId == videoId }
    }

    func status(of videoId: String) -> DownloadedVideo.Status? {
        self.video(videoId)?.status
    }

    /// The bytes of every finished video.
    var totalByteCount: Int64 {
        self.videos.filter { $0.status == .finished }.reduce(0) { $0 + $1.byteCount }
    }

    /// The saved picture of a video, when there is one.
    func thumbnailURL(for videoId: String) -> URL? {
        let url = self.library.thumbnailURL(for: videoId)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// A finished video as something Specto's own player opens: its file in place of a stream.
    func localStream(for videoId: String) -> YouTubeDirectStream? {
        guard let video = self.video(videoId), video.status == .finished else { return nil }
        let url = self.library.fileURL(for: videoId)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        var stream = YouTubeDirectStream(
            videoId: videoId,
            title: video.title,
            channelName: video.channelName,
            duration: video.duration > 0 ? video.duration : nil,
            manifestURL: url
        )
        stream.videoHeights = video.height > 0 ? [video.height] : []
        return stream
    }

    /// A listed video as the rest of the app knows videos, to open its page.
    func asVideo(_ download: DownloadedVideo) -> YouTubeVideo {
        YouTubeVideo(
            videoId: download.videoId,
            title: download.title,
            channelName: download.channelName,
            channelId: download.channelId,
            lengthText: download.lengthText,
            thumbnailURL: self.thumbnailURL(for: download.videoId)
        )
    }

    // MARK: Changing

    /// Lists a video and downloads it when its turn comes.
    ///
    /// - Parameter height: the quality the viewer chose (`DownloadQualitySheet`).
    func download(_ video: YouTubeVideo, height: Int) {
        guard !video.isLive else { return }
        let entry = DownloadedVideo(
            videoId: video.videoId,
            title: video.title,
            channelName: video.channelName,
            channelId: video.channelId,
            lengthText: video.lengthText,
            requestedHeight: height
        )
        guard self.library.add(entry) else { return }
        self.videos = self.library.videos
        self.saveThumbnail(of: video)
        self.startNext()
    }

    /// Puts a failed download back in line.
    func retry(_ videoId: String) {
        guard self.status(of: videoId) == .failed else { return }
        self.library.update(videoId) { video in
            video.status = .waiting
            video.failure = nil
            video.failureReason = nil
        }
        self.videos = self.library.videos
        self.startNext()
    }

    /// Starts what waits: the viewer's own try after a wait for a connection.
    func resume() {
        self.startNext()
    }

    /// Forgets a video and removes its file; one that is being downloaded stops.
    func remove(_ videoId: String) {
        if self.activeVideoId == videoId {
            self.task?.cancel()
            self.session?.stop()
        }
        self.library.remove(videoId)
        self.videos = self.library.videos
        var positions = self.positions
        if positions.removeValue(forKey: videoId) != nil {
            UserDefaults.standard.set(positions, forKey: Self.positionsKey)
        }
    }

    // MARK: Where a video was left

    /// Where the viewer left a finished video, to go on from there. YouTube keeps an account's
    /// place in a video, and can't be asked without a connection.
    func resumePosition(for videoId: String) -> Double? {
        self.positions[videoId]
    }

    /// Keeps the place a finished video is at, and forgets it near the video's start and end.
    func notePosition(_ seconds: Double, of videoId: String, duration: Double) {
        var positions = self.positions
        positions[videoId] = DownloadResume.place(at: seconds, of: duration)
        UserDefaults.standard.set(positions, forKey: Self.positionsKey)
    }

    private var positions: [String: Double] {
        UserDefaults.standard.dictionary(forKey: Self.positionsKey) as? [String: Double] ?? [:]
    }

    // MARK: Downloading

    private func startNext() {
        guard self.task == nil, let webKit = self.webKit,
              // The one that has waited longest.
              let next = self.library.videos.last(where: { $0.status == .waiting })
        else { return }
        let videoId = next.videoId
        self.library.update(videoId) { $0.status = .downloading }
        self.videos = self.library.videos
        self.activeVideoId = videoId
        self.progress = 0
        self.isWaitingForConnection = false
        UIApplication.shared.isIdleTimerDisabled = true
        self.task = Task { [weak self] in
            await self?.run(videoId: videoId, webKit: webKit)
        }
    }

    private func run(videoId: String, webKit: WebKitManager) async {
        let tracks = self.library.tracksFolder(for: videoId)
        try? FileManager.default.removeItem(at: tracks)
        var failure: (any Error)?
        do {
            // Not started where there is no room for it.
            if let free = self.freeBytes(), free < Self.leastFreeBytes {
                throw CapturedVideoMuxer.MuxError.outOfSpace
            }
            let usesCookieFreeStore = self.auth?.shouldUseCookieFreePlaybackDataStore ?? true
            let configuration = webKit.createWebViewConfiguration(
                websiteDataStore: usesCookieFreeStore ? PlaybackConsentCookie.makeCookieFreePlaybackDataStore() : nil
            )
            let height = self.library.video(videoId)?.requestedHeight ?? DownloadOption.standardHeight
            let session = VideoCaptureSession(
                request: .init(videoId: videoId, height: height, directory: tracks),
                configuration: configuration
            )
            session.onProgress = { [weak self] progress in
                guard let self, self.activeVideoId == videoId else { return }
                self.progress = progress.fraction
            }
            // Off screen WebKit pauses the page's video, and nothing arrives: that is not a
            // download that failed, and it goes on when the app is back.
            session.isOnHold = { UIApplication.shared.applicationState != .active }
            self.session = session
            self.host(session.webView)
            self.logger.info("Download: started")

            let result = try await session.run()
            // The file is written beside the tracks it is made of, which go only afterwards.
            let fileBytes = result.media.video.byteCount + result.media.audio.byteCount
            if let free = self.freeBytes(), free < fileBytes + Self.spareBytes {
                throw CapturedVideoMuxer.MuxError.outOfSpace
            }
            let output = try await CapturedVideoMuxer.mux(result.media, to: self.library.fileURL(for: videoId))
            // Removed meanwhile, and perhaps asked for again: that entry is not this run's.
            try Task.checkCancellation()
            let quality = DownloadOption.quality(width: output.width, height: output.height)
            self.library.update(videoId) { video in
                video.status = .finished
                video.duration = output.duration
                video.height = quality
                video.byteCount = output.byteCount
                // A video opened from a link is listed before its page has said what it is called.
                if video.title.isEmpty || video.title == YouTubeVideo.linkPlaceholderTitle, let title = result.title {
                    video.title = title
                }
                if video.channelName == nil {
                    video.channelName = result.author
                }
            }
            self.logger.info("Download: finished, \(quality)p, \(output.byteCount) bytes")
        } catch {
            failure = error
        }
        try? FileManager.default.removeItem(at: tracks)

        // A removed video is no longer listed, and `update` leaves the list as it is.
        var waitsForConnection = false
        if let failure, !(failure is CancellationError), !Task.isCancelled {
            if case .network = failure as? VideoCaptureError {
                // YouTube could not be reached at all: the video is still wanted. It waits for a
                // connection, and so do the ones behind it, which would only fail the same way.
                self.logger.info("Download: no connection; waiting")
                self.library.update(videoId) { $0.status = .waiting }
                waitsForConnection = true
            } else {
                self.logger.error("Download: failed (\(String(describing: failure)))")
                let (kind, reason) = Self.describe(failure)
                self.library.update(videoId) { video in
                    video.status = .failed
                    video.failure = kind
                    video.failureReason = reason
                }
            }
        }
        self.session = nil
        self.task = nil
        self.activeVideoId = nil
        self.progress = 0
        self.videos = self.library.videos
        UIApplication.shared.isIdleTimerDisabled = false
        self.endBackgroundTime()
        self.isWaitingForConnection = waitsForConnection
        if !waitsForConnection {
            self.startNext()
        }
    }

    /// What the device has free for a file the viewer asked for; nil when it won't say.
    private func freeBytes() -> Int64? {
        let keys: Set<URLResourceKey> = [.volumeAvailableCapacityForImportantUsageKey, .volumeAvailableCapacityKey]
        guard let values = try? self.library.root.resourceValues(forKeys: keys) else { return nil }
        if let free = values.volumeAvailableCapacityForImportantUsage, free > 0 {
            return free
        }
        return values.volumeAvailableCapacity.map(Int64.init)
    }

    private static func describe(_ error: any Error) -> (DownloadedVideo.Failure, String?) {
        if StorageShortage.isCause(of: error) {
            return (.storage, nil)
        }
        if let capture = error as? VideoCaptureError {
            switch capture {
            case let .refused(reason):
                return (.refused, reason)
            case .live:
                return (.live, nil)
            case .pageDidNotLoad, .stalled, .interrupted, .network:
                return (.interrupted, nil)
            }
        }
        if let format = error as? MP4Error, format == .protected {
            return (.protected, nil)
        }
        return (.interrupted, nil)
    }

    /// Puts the capturing web view into the app's window, under everything: a page plays only
    /// in a web view that is in a window and not hidden.
    private func host(_ webView: WKWebView) {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else {
            self.logger.error("Download: no window to keep the page in")
            return
        }
        webView.isUserInteractionEnabled = false
        webView.accessibilityElementsHidden = true
        webView.alpha = 0.02
        window.insertSubview(webView, at: 0)
    }

    private func saveThumbnail(of video: YouTubeVideo) {
        // A video opened from a link has no picture of its own yet, and one opened from this list
        // has the file that went with the download it replaces: YouTube's picture for its ID.
        let known = video.thumbnailURL.flatMap { $0.scheme == "https" ? $0 : nil }
        guard let url = known ?? URL(string: "https://i.ytimg.com/vi/\(video.videoId)/mqdefault.jpg") else { return }
        let destination = self.library.thumbnailURL(for: video.videoId)
        Task { [weak self] in
            guard let (data, response) = try? await URLSession.shared.data(from: url),
                  (response as? HTTPURLResponse)?.statusCode == 200
            else { return }
            try? data.write(to: destination, options: .atomic)
            self?.thumbnailRevision += 1
        }
    }

    // MARK: Leaving the app

    /// The half minute or so the system gives an app that has left the screen: enough for a
    /// download that is nearly there.
    private func askForBackgroundTime() {
        guard self.task != nil, self.backgroundTask == .invalid else { return }
        self.backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "Specto download") { [weak self] in
            Task { @MainActor in self?.endBackgroundTime() }
        }
    }

    private func endBackgroundTime() {
        guard self.backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(self.backgroundTask)
        self.backgroundTask = .invalid
    }
}
