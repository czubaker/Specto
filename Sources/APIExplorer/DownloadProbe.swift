import AppKit
import AVFoundation
import Foundation
import SpectoDownloadCore
import WebKit

/// `download <videoId>`: downloads a video on the Mac the way the iPhone and iPad app does
/// (`SpectoDownloadCore`, ADR-0086), signed out and muted, and reads the finished file back.
///
/// Run it before changing the capture script or the assembler, and when a download in the app
/// stops working: YouTube's page changes without notice.
///
/// - Parameter seconds: stops after that long and says how fast it went, for comparing ways to
///   lead the player forward without waiting for whole downloads.
@MainActor
func exploreDownload(videoId: String, height: Int, output: String?, keepsTracks: Bool = false, seconds: Double? = nil) async {
    print("📥 Download of \(videoId) at up to \(height)p (watch page in a web view, signed out, muted)")
    NSApplication.shared.setActivationPolicy(.accessory)

    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("specto-download-\(UUID().uuidString)")
    let destination = output.map { URL(fileURLWithPath: $0) } ?? folder.appendingPathComponent("\(videoId).mp4")
    let isInFolder = output == nil

    let configuration = WKWebViewConfiguration()
    let store = WKWebsiteDataStore.nonPersistent()
    // The answer "Reject all" to YouTube's cookie question (`PlaybackConsentCookie` in the app).
    if let consent = HTTPCookie(properties: [
        .name: "SOCS", .value: "CAE=", .domain: ".youtube.com", .path: "/", .secure: "TRUE",
        .expires: Date().addingTimeInterval(86400),
    ]) {
        await store.httpCookieStore.setCookie(consent)
    }
    configuration.websiteDataStore = store

    let session = VideoCaptureSession(
        request: .init(videoId: videoId, height: height, directory: folder.appendingPathComponent("tracks")),
        configuration: configuration
    )
    // Kept in step with `WebKitManager.userAgent` in the app.
    session.webView.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
    // A web view outside a window never starts its video.
    let window = NSWindow(contentRect: session.webView.frame, styleMask: [.borderless], backing: .buffered, defer: false)
    window.contentView = session.webView
    window.alphaValue = 0.01
    window.ignoresMouseEvents = true
    window.orderBack(nil)

    let started = Date()
    var lastReport = Date.distantPast
    var first: (time: Date, seconds: Double)?
    session.onProgress = { [weak session] progress in
        if let seconds, progress.seconds > 0 {
            let begin = first ?? (Date(), progress.seconds)
            first = begin
            let passed = Date().timeIntervalSince(begin.time)
            if passed >= seconds {
                print(String(
                    format: "   ⏱ %.0f s of video in %.0f s: %.1f times its own pace, %.2f MB a second, %dp",
                    progress.seconds - begin.seconds, passed, (progress.seconds - begin.seconds) / passed,
                    Double(progress.byteCount) / 1_000_000 / passed, progress.height
                ))
                session?.stop()
                try? FileManager.default.removeItem(at: folder)
                exit(0)
            }
        }
        guard Date().timeIntervalSince(lastReport) >= 2 else { return }
        lastReport = Date()
        print(String(
            format: "   %3.0f%%  %4.0f of %4.0f s, %6.1f MB, %dp%@",
            progress.fraction * 100, progress.seconds, progress.duration,
            Double(progress.byteCount) / 1_000_000, progress.height, progress.isWaitingForAd ? ", an advertisement plays" : ""
        ))
    }

    do {
        let result = try await session.run()
        let captured = Date().timeIntervalSince(started)
        print(String(
            format: "   captured %.0f s of video in %.0f s (%.1f times its own pace): picture %dx%d %.1f MB, sound %.1f MB",
            result.duration, captured, result.duration / max(captured, 1),
            result.media.video.width, result.media.video.height,
            Double(result.media.video.byteCount) / 1_000_000, Double(result.media.audio.byteCount) / 1_000_000
        ))
        print("   title: \(result.title ?? "?") — \(result.author ?? "?")")
        // How the system reads each track's file, before the two become one.
        for (name, track) in [("picture", result.media.video), ("sound", result.media.audio)] {
            let asset = AVURLAsset(url: track.url)
            let duration = await (try? asset.load(.duration).seconds) ?? -1
            let range = await (try? asset.load(.tracks).first?.load(.timeRange))
            print(String(
                format: "   %@ file: %.2f s by its fragments; the system reads %.2f s, track from %.2f for %.2f s",
                name, track.duration, duration, range?.start.seconds ?? -1, range?.duration.seconds ?? -1
            ))
        }
        let muxStarted = Date()
        let output = try await CapturedVideoMuxer.mux(result.media, to: destination)
        print(String(
            format: "   ✅ one file in %.1f s: %.1f s, %dx%d, %.1f MB",
            Date().timeIntervalSince(muxStarted), output.duration, output.width, output.height, Double(output.byteCount) / 1_000_000
        ))
        // That the picture really decodes, near the start, in the middle and near the end.
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: destination))
        generator.requestedTimeToleranceBefore = CMTime(seconds: 1, preferredTimescale: 600)
        generator.requestedTimeToleranceAfter = CMTime(seconds: 1, preferredTimescale: 600)
        var frames: [String] = []
        for part in [0.02, 0.5, 0.98] {
            let time = CMTime(seconds: output.duration * part, preferredTimescale: 600)
            let frame = try? await generator.image(at: time)
            frames.append(frame.map { "\($0.image.width)x\($0.image.height) at \(Int($0.actualTime.seconds)) s" } ?? "none")
        }
        print("   frames decoded: \(frames.joined(separator: ", "))")
        print("   \(destination.path)")
        if keepsTracks {
            print("   tracks kept in \(folder.appendingPathComponent("tracks").path)")
        } else {
            // The finished file is in this folder too when no other place was given.
            try? FileManager.default.removeItem(at: isInFolder ? folder.appendingPathComponent("tracks") : folder)
        }
    } catch {
        print("   ❌ \(error)")
        try? FileManager.default.removeItem(at: folder)
    }
    window.orderOut(nil)
}
