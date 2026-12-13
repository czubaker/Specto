import SwiftUI

// MARK: - App Environment

// What the main window hands its pages through the environment. Kept apart from
// `SpectoApp`, which is the Mac's alone, so the iPad can compile the views that read them.

extension EnvironmentValues {
    @Entry var searchFocusTrigger: Binding<Bool> = .constant(false)
}

extension EnvironmentValues {
    /// Bumped for a music section when its tab is picked while on screen,
    /// which takes it back to its first page. (Named for the sidebar the
    /// tabs replaced.)
    @Entry var sidebarNavigationReselectGenerations: Binding<[NavigationItem: Int]> = .constant([:])
}

extension EnvironmentValues {
    @Entry var navigationSelection: Binding<NavigationItem?> = .constant(nil)
}

extension EnvironmentValues {
    @Entry var showCommandBar: Binding<Bool> = .constant(false)
}

extension EnvironmentValues {
    @Entry var showWhatsNew: Binding<Bool> = .constant(false)
}

extension EnvironmentValues {
    @Entry var usesLegacyMacOS15UI = false
}

#if os(macOS)
    /// The music Library's model is the Mac's alone so far.
    extension EnvironmentValues {
        @Entry var libraryViewModel: LibraryViewModel?
    }
#endif

extension EnvironmentValues {
    @Entry var onPlaylistDeleted: (() -> Void)?
}
