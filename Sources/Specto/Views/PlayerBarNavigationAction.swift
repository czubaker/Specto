import SwiftUI

// MARK: - PlayerBarNavigationAction

struct PlayerBarNavigationAction: @unchecked Sendable, Equatable {
    /// The navigation stack the links push onto. Actions for one stack are
    /// equal, so the window's player bar hears of a new one only when another
    /// section's stack is on screen.
    var stackID: UUID?
    var openArtist: ((Artist) -> Void)?
    var openAlbum: ((Playlist) -> Void)?

    static let disabled = PlayerBarNavigationAction()

    /// Opens artists and albums by pushing them onto `path`.
    static func appending(to path: Binding<NavigationPath>, stackID: UUID? = nil) -> PlayerBarNavigationAction {
        PlayerBarNavigationAction(
            stackID: stackID,
            openArtist: { path.wrappedValue.append($0) },
            openAlbum: { path.wrappedValue.append($0) }
        )
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.stackID == rhs.stackID
            && (lhs.openArtist == nil) == (rhs.openArtist == nil)
            && (lhs.openAlbum == nil) == (rhs.openAlbum == nil)
    }
}

/// Set on the window's player bar from the page on screen
/// (`musicPlayerBarInset()`).
extension EnvironmentValues {
    @Entry var playerBarNavigationAction: PlayerBarNavigationAction = .disabled
    /// IDs of the album page on screen, including its OLAK/MPRE aliases.
    @Entry var playerBarCurrentAlbumIDs: Set<String> = []
    @Entry var playerBarCurrentArtistID: String?
}

// MARK: - PlayerBarCurrentRoute

/// Matches player bar link targets against the album or artist page hosting the player bar,
/// so links to the page already on screen stay inert.
enum PlayerBarCurrentRoute {
    static func albumIDs(for playlist: Playlist, detail: PlaylistDetail?) -> Set<String> {
        guard playlist.isAlbum else { return [] }
        // An album opened by its OLAK ID loads the album's playlist page, whose tracks name its MPRE ID.
        let trackAlbumIDs = detail?.tracks.compactMap(\.album).filter(\.hasNavigableId).map(\.id) ?? []
        return Set([playlist.id, playlist.libraryTargetId, detail?.libraryTargetId].compactMap(\.self) + trackAlbumIDs)
    }

    static func isAlbum(_ album: Playlist, in routeAlbumIDs: Set<String>) -> Bool {
        !routeAlbumIDs.isDisjoint(with: [album.id, album.libraryTargetId].compactMap(\.self))
    }

    static func isArtist(_ artist: Artist, routeArtistID: String?) -> Bool {
        guard let routeArtistID else { return false }
        return artist.id == routeArtistID || artist.publicChannelId == routeArtistID
    }
}

// MARK: - PlayerBarMusicNavigationModifier

private struct PlayerBarMusicNavigationModifier: ViewModifier {
    @Binding var navigationPath: NavigationPath
    /// Identifies this stack's action for as long as the stack is on screen.
    @State private var stackID = UUID()

    func body(content: Content) -> some View {
        let action = PlayerBarNavigationAction.appending(to: self.$navigationPath, stackID: self.stackID)
        content.transformPreference(PlayerBarPageContextKey.self) { context in
            context.navigation = action
        }
    }
}

extension View {
    /// Routes the window's player bar artist/album links onto `path`, the
    /// section's stack.
    ///
    /// Apply this to the `NavigationStack` itself, so it applies whichever
    /// page is on top.
    func playerBarMusicNavigation(path: Binding<NavigationPath>) -> some View {
        self.modifier(PlayerBarMusicNavigationModifier(navigationPath: path))
    }
}

// MARK: - SidebarReselectNavigationModifier

private struct SidebarReselectNavigationModifier: ViewModifier {
    @Binding var navigationPath: NavigationPath
    let navigationItem: NavigationItem
    @Environment(\.sidebarNavigationReselectGenerations) private var reselectGenerations

    func body(content: Content) -> some View {
        content.onChange(of: self.reselectGenerations.wrappedValue[self.navigationItem, default: 0]) { _, _ in
            guard !self.navigationPath.isEmpty else { return }
            self.navigationPath = NavigationPath()
        }
    }
}

extension View {
    func popsNavigationStackOnSidebarReselect(
        path: Binding<NavigationPath>,
        for navigationItem: NavigationItem
    ) -> some View {
        self.modifier(SidebarReselectNavigationModifier(
            navigationPath: path,
            navigationItem: navigationItem
        ))
    }
}
