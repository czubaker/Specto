import SwiftUI

// MARK: - LibraryScreen

/// You: the account, and its history, playlists, Watch Later and liked videos, and the videos
/// downloaded to the device.
struct LibraryScreen: View {
    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService

    /// Whether this is a tab's first screen rather than the page the account button opens.
    var isTab = false

    var body: some View {
        List {
            Section {
                self.accountRow
            }
            if self.authService.hasPersonalAccount {
                Section {
                    NavigationLink(value: MobileRoute.history) {
                        Label(String(localized: "History"), systemImage: "clock.arrow.circlepath")
                    }
                    NavigationLink(value: MobileRoute.playlists) {
                        Label(String(localized: "Playlists"), systemImage: "list.and.film")
                    }
                    NavigationLink(value: MobileRoute.playlist(id: "WL", title: String(localized: "Watch Later"))) {
                        Label(String(localized: "Watch Later"), systemImage: "clock")
                    }
                    NavigationLink(value: MobileRoute.playlist(id: "LL", title: String(localized: "Liked Videos"))) {
                        Label(String(localized: "Liked Videos"), systemImage: "hand.thumbsup")
                    }
                }
            }
            // The same for everyone, so they are here signed out as well.
            Section {
                NavigationLink(value: MobileRoute.explore) {
                    Label(String(localized: "Explore"), systemImage: "globe")
                }
                NavigationLink(value: MobileRoute.shorts) {
                    Label(String(localized: "Shorts"), systemImage: "rectangle.portrait.on.rectangle.portrait.angled")
                }
            }
            // On the device, so they are here without an account and without a connection.
            Section {
                NavigationLink(value: MobileRoute.downloads) {
                    Label(String(localized: "Downloads"), systemImage: "arrow.down.circle")
                }
            }
            Section {
                NavigationLink(value: MobileRoute.settings) {
                    Label(String(localized: "Settings"), systemImage: "gearshape")
                }
            }
        }
        .navigationTitle(String(localized: "You"))
        .toolbar {
            if self.isTab {
                ModeToolbarItem()
                NotificationsToolbarItem()
            }
        }
    }

    @ViewBuilder
    private var accountRow: some View {
        if self.authService.hasPersonalAccount {
            HStack(spacing: 14) {
                ChannelAvatar(url: self.accountService.currentAccount?.thumbnailURL, size: 52)
                VStack(alignment: .leading, spacing: 2) {
                    Text(self.accountService.currentAccount?.name ?? String(localized: "Loading account…"))
                        .font(.headline)
                    if let handle = self.accountService.currentAccount?.handle {
                        Text(handle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .accessibilityElement(children: .combine)
        } else {
            Button {
                self.authService.startLogin()
            } label: {
                Label(String(localized: "Sign in with Google"), systemImage: "person.crop.circle.badge.plus")
            }
        }
    }
}

// MARK: - AccountToolbarItem

/// The account picture in a tab's navigation bar; tapping it opens You, where the account, its
/// library and Settings are, signed in or not. In a window with the Mac's player bar, every page
/// has it at the end of the window's items instead (`iPadWindowToolbar`).
struct AccountToolbarItem: ToolbarContent {
    @State private var playerBarPlace = PlayerBarPlace.shared

    var body: some ToolbarContent {
        if !self.playerBarPlace.hasPlayerBar {
            ToolbarItem(placement: .topBarTrailing) {
                AccountBarButton()
            }
            .sharedBackgroundVisibility(.hidden)
        }
    }
}

// MARK: - AccountBarButton

/// The account picture itself, or a person where there is no account.
struct AccountBarButton: View {
    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService
    @Environment(AppRouter.self) private var router

    var body: some View {
        Button {
            self.router.openYou()
        } label: {
            // One circle either way. Left to the bar, a picture gets the bar's own glass
            // behind it with room at the sides, which makes the round picture an oval.
            Group {
                if self.authService.hasPersonalAccount, let url = self.accountService.currentAccount?.thumbnailURL {
                    ChannelAvatar(url: url, size: BarControl.height)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .barControlGlass(isRound: true)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(String(localized: "You"))
    }
}
