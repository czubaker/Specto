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

extension PlayerService {
    /// Whether the main window shows the music player bar.
    var showsMainWindowPlayerBar: Bool {
        PlayerBarVisibility.showsMusicBar(
            hasCurrentTrack: self.currentTrack != nil,
            hasQueue: !self.queueEntries.isEmpty,
            isMiniPlayerOnScreen: self.isMiniPlayerVisible && !self.isMiniPlayerMiniaturized
        )
    }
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

// MARK: - Music Player Bar

extension View {
    /// The main window's one music player bar, under the section on screen
    /// and every page pushed onto its stack. Pages don't add their own: a
    /// bottom inset around a navigation stack reaches its pushed pages, so a
    /// page's bar would sit on top of the section's (ADR-0054).
    ///
    /// What the bar's links need from the page on screen (the stack to push
    /// onto, the album or artist page that's open) comes up from the pages
    /// as a preference: ``playerBarMusicNavigation(path:)`` on each section's
    /// stack, ``playerBarPage(albumIDs:artistID:)`` on each pushed page.
    func musicPlayerBarInset() -> some View {
        self.modifier(MusicPlayerBarInsetModifier())
    }

    /// Declares a page the window's music player bar may sit under: an album
    /// page passes its IDs and an artist page its ID, so the bar's links to
    /// the page already on screen stay inert. Every page pushed onto a music
    /// stack declares itself, so a covered page's IDs don't outlive it.
    func playerBarPage(albumIDs: Set<String> = [], artistID: String? = nil) -> some View {
        self.preference(
            key: PlayerBarPageContextKey.self,
            value: PlayerBarPageContext(page: PlayerBarPageContext.Page(albumIDs: albumIDs, artistID: artistID))
        )
    }
}

// MARK: - MusicPlayerBarInsetModifier

private struct MusicPlayerBarInsetModifier: ViewModifier {
    @Environment(PlayerService.self) private var playerService
    @State private var context = PlayerBarPageContext()
    @State private var incomingLinks = IncomingLinkNavigator.shared

    func body(content: Content) -> some View {
        content
            .onPreferenceChange(PlayerBarPageContextKey.self) { context in
                self.context = context
            }
            // A link's music page (ADR-0059) goes onto the section's stack,
            // like the bar's own artist and album links. It waits for the
            // stack when the link switched sources or reopened the window.
            .onChange(of: self.incomingLinks.musicRequest, initial: true) {
                self.openIncomingMusicLink()
            }
            .onChange(of: self.context.navigation) {
                self.openIncomingMusicLink()
            }
            .modifier(PlayerBarInsetModifier(isAvailable: self.playerService.showsMainWindowPlayerBar) {
                PlayerBar()
                    .environment(\.playerBarNavigationAction, self.context.navigation)
                    .environment(\.playerBarCurrentAlbumIDs, self.context.page?.albumIDs ?? [])
                    .environment(\.playerBarCurrentArtistID, self.context.page?.artistID)
            })
    }

    private func openIncomingMusicLink() {
        let navigation = self.context.navigation
        guard navigation != .disabled, let page = self.incomingLinks.takeMusicPage() else { return }
        IncomingLinkNavigator.open(page, with: navigation)
    }
}

// MARK: - PlayerBarPageContext

/// What the music page on screen tells the window's player bar.
struct PlayerBarPageContext: Equatable, Sendable {
    /// The page's album or artist, set by ``View/playerBarPage(albumIDs:artistID:)``.
    struct Page: Equatable, Sendable {
        var albumIDs: Set<String> = []
        var artistID: String?
    }

    /// Where the bar's artist and album links go: the section's stack.
    var navigation: PlayerBarNavigationAction = .disabled
    /// The page on top of the stack; nil when no page declared itself.
    var page: Page?
}

// MARK: - PlayerBarPageContextKey

struct PlayerBarPageContextKey: PreferenceKey {
    static let defaultValue = PlayerBarPageContext()

    /// A stack reports every page on it, covered ones included, from the
    /// root up, so the last page that declares itself is the one on top.
    static func reduce(value: inout PlayerBarPageContext, nextValue: () -> PlayerBarPageContext) {
        let next = nextValue()
        if let page = next.page {
            value.page = page
        }
        if next.navigation != .disabled {
            value.navigation = next.navigation
        }
    }
}
