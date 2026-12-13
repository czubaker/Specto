import SwiftUI

// MARK: - PlayerBarVisibility

/// When the main window shows a source's player bar (ADR-0054): once
/// something is loaded or queued on that source, and not while a pop-out
/// window with controls of its own plays it.
enum PlayerBarVisibility {
    /// YouTube Music: a track (a placeholder stands in from the moment one is
    /// asked for) or a queue, unless the mini player, which has its own
    /// controls, is on screen. The music video window has none, so the bar
    /// stays while it's open.
    static func showsMusicBar(
        hasCurrentTrack: Bool,
        hasQueue: Bool,
        isMiniPlayerOnScreen: Bool
    ) -> Bool {
        (hasCurrentTrack || hasQueue) && !isMiniPlayerOnScreen
    }

    /// YouTube: a video or a queue, unless the video plays in the pop-out
    /// window, which carries the bar, and that window isn't in the Dock.
    static func showsYouTubeBar(
        hasCurrentVideo: Bool,
        hasQueue: Bool,
        isPoppedOutOnScreen: Bool
    ) -> Bool {
        (hasCurrentVideo || hasQueue) && !isPoppedOutOnScreen
    }

    /// Slides the bar in and out, or fades it with Reduce Motion.
    static func transition(reduceMotion: Bool) -> AnyTransition {
        reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity)
    }

    static let animation = AppAnimation.standard
}

extension YouTubePlayerService {
    /// Whether the main window shows the YouTube player bar.
    var showsMainWindowPlayerBar: Bool {
        PlayerBarVisibility.showsYouTubeBar(
            hasCurrentVideo: self.currentVideo != nil,
            hasQueue: !self.videoQueue.isEmpty,
            isPoppedOutOnScreen: self.surfaceLocation == .floating && !self.isFloatingWindowMiniaturized
        )
    }
}

// MARK: - PlayerBarInsetModifier

/// Puts a player bar in the bottom inset while it is available, sliding it
/// (and the content's inset) in and out when that changes. `isHidden` takes
/// it out at once, for a page that hands the controls elsewhere.
struct PlayerBarInsetModifier<Bar: View>: ViewModifier {
    let isAvailable: Bool
    var isHidden = false
    @ViewBuilder let bar: () -> Bar

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// `isAvailable` as last animated to; nil until the view appears, so a
    /// page pushed while something plays starts with its bar in place.
    @State private var shownAvailability: Bool?

    func body(content: Content) -> some View {
        let showsBar = !self.isHidden && (self.shownAvailability ?? self.isAvailable)
        content
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if showsBar {
                    self.bar()
                        .transition(PlayerBarVisibility.transition(reduceMotion: self.reduceMotion))
                }
            }
            .onChange(of: self.isAvailable, initial: true) { _, isAvailable in
                guard self.shownAvailability != nil else {
                    self.shownAvailability = isAvailable
                    return
                }
                withAnimation(PlayerBarVisibility.animation) {
                    self.shownAvailability = isAvailable
                }
            }
    }
}
