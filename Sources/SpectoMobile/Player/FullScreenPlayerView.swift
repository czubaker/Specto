import SwiftUI
import UIKit

/// The video over the whole screen, turned to landscape on an iPhone. Also where YouTube's cookie
/// question is shown (`CookieChoice`), upright, with the page as YouTube made it.
struct FullScreenPlayerView: View {
    @Environment(YouTubePlayerService.self) private var player

    @State private var cookieChoice = CookieChoice.shared
    @State private var controller = MobilePlaybackController.shared

    var body: some View {
        ZStack {
            Color.black
                .ignoresSafeArea()
            if self.cookieChoice.isShowingQuestion {
                // YouTube's page, whole, under a bar of Specto's own: the page's header reaches
                // its top edge, so the Close button can't lie over it.
                VStack(spacing: 0) {
                    HStack {
                        self.closeButton(systemImage: "xmark")
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.bottom, 8)
                    YouTubeWatchSurfaceView(location: self.player.surfaceLocation, isFullScreenHost: true)
                }
            } else {
                VideoPlayerView(video: nil, isFullScreen: true)
                    .ignoresSafeArea()
                    .overlay(alignment: .topLeading) {
                        // While the page shows an ad Specto's controls are away; this is the way out.
                        if self.controller.engine == .web, self.player.isShowingAd {
                            self.closeButton(systemImage: "arrow.down.right.and.arrow.up.left")
                                .padding(12)
                        }
                    }
            }
        }
        .statusBarHidden(!self.cookieChoice.isShowingQuestion)
        .persistentSystemOverlays(.hidden)
        .onAppear {
            if !self.cookieChoice.isShowingQuestion {
                OrientationLock.hold(.landscape)
            }
        }
        .onDisappear {
            OrientationLock.hold(nil)
            NativeVideoPlayer.shared.fillsScreen = false
            // The cover can also be closed by the system; keep the player's state in step.
            self.close()
        }
        .onChange(of: self.player.currentVideo == nil) { _, isGone in
            if isGone {
                self.close()
            }
        }
    }

    private func closeButton(systemImage: String) -> some View {
        Button {
            self.close()
        } label: {
            Image(systemName: systemImage)
                .font(.headline)
                .frame(width: 44, height: 44)
        }
        .buttonStyle(.glass)
        .buttonBorderShape(.circle)
        .accessibilityLabel(String(localized: "Close"))
    }

    private func close() {
        if self.cookieChoice.isShowingQuestion {
            self.cookieChoice.dismissQuestion(player: self.player)
        } else {
            YouTubeVideoWindowController.shared.setFullScreen(false, for: self.player)
        }
    }
}
