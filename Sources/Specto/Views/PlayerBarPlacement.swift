import SwiftUI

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
        self.modifier(PlayerBarPageModifier(page: PlayerBarPageContext.Page(albumIDs: albumIDs, artistID: artistID)))
    }
}

// MARK: - PlayerBarPageModifier

private struct PlayerBarPageModifier: ViewModifier {
    let page: PlayerBarPageContext.Page
    /// When this page was made, among the pages that declare themselves. The
    /// top of a stack is the newest page still on it.
    @State private var order = PlayerBarPageOrder.next()

    func body(content: Content) -> some View {
        content.preference(
            key: PlayerBarPageContextKey.self,
            value: PlayerBarPageContext(page: self.page, pageOrder: self.order)
        )
    }
}

// MARK: - PlayerBarPageOrder

/// Numbers the pages that declare themselves, in the order they are made. Not a count of
/// pages: the modifier's initial value is evaluated each time a page's body is, so the number
/// moves on at every redraw, while a page keeps the one it got when it was made.
@MainActor
private enum PlayerBarPageOrder {
    private static var last = 0

    static func next() -> Int {
        self.last += 1
        return self.last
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
    /// When `page` was made: a later page has a higher number.
    var pageOrder = 0
}

// MARK: - PlayerBarPageContextKey

struct PlayerBarPageContextKey: PreferenceKey {
    static let defaultValue = PlayerBarPageContext()

    /// A stack reports every page on it, covered ones included. The page on
    /// top is the newest of them, whatever order the stack reports them in:
    /// usually from the root up, but nothing promises that while one push
    /// overtakes another's transition. Between pages of one age, the last
    /// to declare itself wins.
    static func reduce(value: inout PlayerBarPageContext, nextValue: () -> PlayerBarPageContext) {
        let next = nextValue()
        if let page = next.page, value.page == nil || next.pageOrder >= value.pageOrder {
            value.page = page
            value.pageOrder = next.pageOrder
        }
        if next.navigation != .disabled {
            value.navigation = next.navigation
        }
    }
}
