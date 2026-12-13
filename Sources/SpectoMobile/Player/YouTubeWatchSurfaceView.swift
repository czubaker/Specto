import SwiftUI
import UIKit
import WebKit

// MARK: - YouTubeWatchSurfaceView

/// Shows the video: hosts the one view that draws it, the own player's layer or the web
/// player's web view, whichever has the video (`MobilePlaybackController`).
///
/// The watch page, the mini player and the full screen player each have one of these. Whichever
/// is where the player's surface currently is moves the video's view into itself, as on the Mac
/// (`Sources/Specto/Views/YouTube/YouTubeWatchSurfaceView.swift`).
struct YouTubeWatchSurfaceView: View {
    @Environment(YouTubePlayerService.self) private var youtubePlayer

    /// When present, this host takes the video only while that video is the selected one.
    let expectedVideoId: String?

    /// Where this host shows the video; it takes the video only while the player's surface is there.
    let location: YouTubePlayerService.SurfaceLocation

    /// A host that outranks the other hosts at the same location while it is on screen: the full
    /// screen player, over the watch page it was opened from.
    let isFullScreenHost: Bool

    @State private var controller = MobilePlaybackController.shared
    @State private var window = YouTubeVideoWindowController.shared

    init(
        expectedVideoId: String? = nil,
        location: YouTubePlayerService.SurfaceLocation = .inline,
        isFullScreenHost: Bool = false
    ) {
        self.expectedVideoId = expectedVideoId
        self.location = location
        self.isFullScreenHost = isFullScreenHost
    }

    var body: some View {
        // Everything that decides who holds the video is read here and handed over as plain
        // values, so the host is updated whenever one of them changes.
        SurfaceHost(
            player: self.youtubePlayer,
            expectedVideoId: self.expectedVideoId,
            location: self.location,
            isFullScreenHost: self.isFullScreenHost,
            surfaceLocation: self.youtubePlayer.surfaceLocation,
            selectedVideoId: self.youtubePlayer.currentVideo?.videoId,
            isFullScreen: self.window.isFullScreen,
            engine: self.controller.engine,
            surfaceRevision: self.controller.surfaceRevision
        )
    }
}

// MARK: - SurfaceHost

private struct SurfaceHost: UIViewRepresentable {
    let player: YouTubePlayerService
    let expectedVideoId: String?
    let location: YouTubePlayerService.SurfaceLocation
    let isFullScreenHost: Bool
    let surfaceLocation: YouTubePlayerService.SurfaceLocation
    let selectedVideoId: String?
    let isFullScreen: Bool
    let engine: MobilePlaybackController.Engine
    /// Changes whenever the view that draws the video may be a new one.
    let surfaceRevision: Int

    func makeUIView(context _: Context) -> YouTubeWatchContainerView {
        let container = YouTubeWatchContainerView()
        container.backgroundColor = .black
        container.clipsToBounds = true
        return container
    }

    func updateUIView(_ container: YouTubeWatchContainerView, context _: Context) {
        let player = self.player
        let location = self.location
        let expectedVideoId = self.expectedVideoId
        let isFullScreenHost = self.isFullScreenHost
        container.claimSurface = { [weak container] in
            guard let container, player.surfaceLocation == location else { return }
            // While the video is full screen, only the full screen host may hold it.
            guard isFullScreenHost == YouTubeVideoWindowController.shared.isFullScreen else { return }
            let selectedVideoId = player.currentVideo?.videoId
            switch MobilePlaybackController.shared.engine {
            case .own:
                guard expectedVideoId == nil || expectedVideoId == selectedVideoId else { return }
                let layerView = NativeVideoPlayer.shared.layerView
                if layerView.superview !== container {
                    container.addSubview(layerView)
                }
                layerView.fill(container)
            case .web:
                NativeVideoPlayer.shared.layerView.removeFromSuperview()
                YouTubeWatchWebView.shared.ensureInHierarchy(
                    container: container,
                    expectedVideoId: expectedVideoId,
                    selectedVideoId: selectedVideoId
                )
            }
        }
        guard self.surfaceLocation == location,
              isFullScreenHost == self.isFullScreen,
              expectedVideoId == nil || expectedVideoId == self.selectedVideoId
        else {
            return
        }
        container.claimSurfaceIfOnScreen()
    }
}

// MARK: - YouTubeWatchContainerView

/// The native view the video's view sits in. It takes the video only while it is in a window: a
/// navigation stack keeps covered pages alive, and a covered watch page must not pull the video
/// away from the page on screen.
final class YouTubeWatchContainerView: UIView {
    var claimSurface: (() -> Void)?

    func claimSurfaceIfOnScreen() {
        guard self.window != nil else { return }
        self.claimSurface?()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        self.claimSurfaceIfOnScreen()
    }
}
