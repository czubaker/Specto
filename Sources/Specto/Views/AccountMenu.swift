// AccountMenu.swift
// Specto
//
// The account avatar at the trailing end of the main window's toolbar, and its
// menu: the account and its switching, then the app's own items.

import SwiftUI

// MARK: - AccountSwitcherSignOutDisposition

enum AccountSwitcherSignOutDisposition: Equatable {
    case dismiss
    case presentFailure
}

// MARK: - AccountSwitcherSignOutFlow

@MainActor
enum AccountSwitcherSignOutFlow {
    /// AuthService owns durable preflight and its registered account preparation.
    /// Callers must not prepare AccountService independently before this operation.
    static func perform(
        signOut: () async -> Bool
    ) async -> AccountSwitcherSignOutDisposition {
        await signOut() ? .dismiss : .presentFailure
    }
}

// MARK: - AccountMenuAction

/// What an account menu item does.
enum AccountMenuAction: Hashable {
    case signIn
    case retryAccounts
    case switchAccount(id: String)
    /// Another Google account saved on this Mac (ADR-0070).
    case switchProfile(id: String)
    case addProfile
    /// Move Library: the Guest's library to and from a file, Takeout, and
    /// the signed-in Google account (ADR-0072).
    case moveLibrary
    case guestMode
    case signOut
    case settings
    case toggleTab(id: String)
    case openTab(id: String)
    case customizeTabs
    case appearance(AppAppearance)
    case refresh
    case zoomIn
    case zoomOut
    case commandBar
    case newPlaylist
    case customizePlayerBar
    case customizeWatchPage
    case findLyrics
    case searchLyricsAgain
}

// MARK: - AccountMenuEntry

/// One item of the account menu, as data, so what the menu offers in each
/// state is plain to read and to test.
indirect enum AccountMenuEntry: Identifiable, Equatable {
    /// A line naming what follows, such as the account, drawn as a disabled
    /// item: a menu section would add separators SwiftUI puts even at the
    /// menu's top.
    case header(title: String, subtitle: String? = nil)
    case button(AccountMenuAction, title: String, systemImage: String? = nil, isEnabled: Bool = true, accessibilityID: String? = nil)
    /// A checkmark item, with an optional second line.
    case toggle(AccountMenuAction, title: String, subtitle: String? = nil, isOn: Bool, isEnabled: Bool = true, accessibilityID: String? = nil)
    case submenu(id: String, title: String, systemImage: String? = nil, entries: [AccountMenuEntry])
    case divider(id: String)

    var id: String {
        switch self {
        case let .header(title, _): "header.\(title)"
        case let .submenu(id, _, _, _), let .divider(id): id
        case let .button(action, _, _, _, _), let .toggle(action, _, _, _, _, _): "\(action)"
        }
    }

    /// Every action in the entry and the entries inside it, in menu order.
    var actions: [AccountMenuAction] {
        switch self {
        case let .submenu(_, _, _, entries): entries.flatMap(\.actions)
        case let .button(action, _, _, _, _), let .toggle(action, _, _, _, _, _): [action]
        case .header, .divider: []
        }
    }
}

// MARK: - AccountMenuState

/// Everything the account menu's contents depend on.
struct AccountMenuState {
    enum Account: Equatable {
        /// Not signed in: the menu offers Sign In.
        case signedOut
        /// Signed in, browsing as a guest.
        case guest
        /// Signed in with an account; `current` is nil while it loads.
        case personal(current: UserAccount?, isLoading: Bool, failedToLoad: Bool)
    }

    struct Tab: Equatable {
        let id: String
        let title: String
        let isVisible: Bool
        let canHide: Bool
        /// Whether its page is the one on screen.
        var isSelected = false
    }

    /// A Google account saved on this Mac other than the signed-in one.
    struct Profile: Equatable {
        let id: String
        let title: String
        let subtitle: String?
    }

    var account: Account
    var accounts: [UserAccount] = []
    var isSwitchingAccounts = false
    var otherProfiles: [Profile] = []
    var canAddProfile = false
    var isSwitchingProfiles = false
    var isSigningOut = false
    var source: AppSource = .music
    var tabs: [Tab] = []
    var appearance: AppAppearance = .system
    var canZoomIn = false
    var canZoomOut = false
    /// Whether the page on screen has a refresh (YouTube's pages all do).
    var canRefresh = true
    var supportsCommandBar = false
    var canCreatePlaylist = false
    /// Find Lyrics for the YouTube watch page on top, when it can show lyrics.
    var lyrics: Lyrics?

    enum Lyrics: Equatable {
        /// Nothing looked up yet.
        case canFind
        case searching
        /// Looked up: found (the panel is on the page), not found, or failed.
        case canSearchAgain
    }
}

// MARK: - AccountMenuContent

/// The account menu: the account (switching, Sign Out, or Sign In), then the
/// app's items, then the source's own commands and customization. It holds
/// what the sidebar's footer and the customizable toolbar used to; each of
/// these stays in the menu bar's menus too.
enum AccountMenuContent {
    static func entries(for state: AccountMenuState) -> [AccountMenuEntry] {
        var entries = self.accountEntries(for: state)
        entries.append(.divider(id: "account"))
        // The sections switched off in Tabs in Bar stay a click away here.
        let hiddenTabs = state.tabs.filter { !$0.isVisible }
        if !hiddenTabs.isEmpty {
            entries += hiddenTabs.map { tab in
                .toggle(.openTab(id: tab.id), title: tab.title, isOn: tab.isSelected)
            }
            entries.append(.divider(id: "hiddenTabs"))
        }
        entries += self.appEntries(for: state)
        let sourceEntries = self.sourceEntries(for: state)
        if !sourceEntries.isEmpty {
            entries.append(.divider(id: "app"))
            entries += sourceEntries
        }
        entries.append(.divider(id: "commands"))
        entries.append(.button(.customizePlayerBar, title: String(localized: "Customize Player Bar…"), systemImage: "slider.horizontal.3"))
        if state.source == .video {
            entries.append(.button(
                .customizeWatchPage,
                title: String(localized: "Customize Watch Page…"),
                systemImage: "rectangle.and.text.magnifyingglass"
            ))
        }
        #if os(iOS)
            // What the iPad can do of it (`IPadAccountMenu`).
            entries = IPadAccountMenu.offered(entries)
        #endif
        return entries
    }

    private static func accountEntries(for state: AccountMenuState) -> [AccountMenuEntry] {
        switch state.account {
        case .signedOut:
            var entries: [AccountMenuEntry] = [
                .header(title: String(localized: "Guest"), subtitle: String(localized: "Library on this Mac")),
            ]
            // Accounts saved here stay a click away after the signed-in one
            // is gone.
            if !state.otherProfiles.isEmpty {
                entries.append(self.switchAccountMenu(for: state))
            }
            entries.append(.button(.signIn, title: String(localized: "Sign In"), systemImage: "person.crop.circle.badge.plus"))
            entries.append(self.moveLibraryButton(for: state))
            return entries
        case .guest:
            return [
                .header(title: String(localized: "Guest"), subtitle: String(localized: "Library on this Mac")),
                self.switchAccountMenu(for: state),
                self.moveLibraryButton(for: state),
                self.signOutButton(for: state),
            ]
        case let .personal(current, isLoading, failedToLoad):
            var entries: [AccountMenuEntry] = []
            if let current {
                entries.append(.header(title: current.name, subtitle: current.handle))
            } else {
                if failedToLoad {
                    entries.append(.button(.retryAccounts, title: String(localized: "Failed to load accounts"), systemImage: "arrow.clockwise"))
                } else {
                    // A click retries, as the sidebar's profile did.
                    entries.append(.button(.retryAccounts, title: String(localized: "Loading account…"), isEnabled: !isLoading))
                }
            }
            entries.append(self.switchAccountMenu(for: state))
            entries.append(self.moveLibraryButton(for: state))
            entries.append(self.signOutButton(for: state))
            return entries
        }
    }

    /// Move Library…, with every account: the Guest's library is on this Mac
    /// whichever account is signed in (ADR-0072).
    private static func moveLibraryButton(for state: AccountMenuState) -> AccountMenuEntry {
        .button(
            .moveLibrary,
            title: String(localized: "Move Library…"),
            systemImage: "arrow.up.arrow.down.circle",
            isEnabled: !state.isSwitchingProfiles && !state.isSigningOut,
            accessibilityID: AccessibilityID.AccountSwitcher.moveLibraryButton
        )
    }

    /// The signed-in Google account's channels, the current one checked;
    /// the other Google accounts saved here; the Guest; then Add Google
    /// Account….
    private static func switchAccountMenu(for state: AccountMenuState) -> AccountMenuEntry {
        let isGuest = state.account == .guest || state.account == .signedOut
        var currentID: String?
        if case let .personal(current, _, _) = state.account {
            currentID = current?.id
        }
        var entries: [AccountMenuEntry] = state.accounts.enumerated().map { index, account in
            .toggle(
                .switchAccount(id: account.id),
                title: account.name,
                subtitle: account.handle ?? (account.isPrimary ? String(localized: "Personal") : String(localized: "Brand")),
                isOn: !isGuest && account.id == currentID,
                isEnabled: !state.isSwitchingAccounts,
                accessibilityID: AccessibilityID.AccountSwitcher.accountRow(index: index)
            )
        }
        if !entries.isEmpty {
            entries.append(.divider(id: "accounts"))
        }
        if !state.otherProfiles.isEmpty {
            entries += state.otherProfiles.map { profile in
                .toggle(
                    .switchProfile(id: profile.id),
                    title: profile.title,
                    subtitle: profile.subtitle,
                    isOn: false,
                    isEnabled: !state.isSwitchingProfiles
                )
            }
            entries.append(.divider(id: "profiles"))
        }
        entries.append(.toggle(
            .guestMode,
            title: String(localized: "Guest"),
            subtitle: String(localized: "Library on this Mac"),
            isOn: isGuest,
            isEnabled: !state.isSwitchingProfiles,
            accessibilityID: AccessibilityID.AccountSwitcher.guestModeRow
        ))
        if state.account != .signedOut {
            entries.append(.divider(id: "guest"))
            entries.append(.button(
                .addProfile,
                title: String(localized: "Add Google Account…"),
                systemImage: "person.crop.circle.badge.plus",
                isEnabled: state.canAddProfile && !state.isSwitchingProfiles,
                accessibilityID: AccessibilityID.AccountSwitcher.addAccountButton
            ))
        }
        return .submenu(
            id: "switchAccount",
            title: String(localized: "Switch Account"),
            systemImage: "person.2",
            entries: entries
        )
    }

    private static func signOutButton(for state: AccountMenuState) -> AccountMenuEntry {
        .button(
            .signOut,
            title: String(localized: "Sign Out"),
            systemImage: "rectangle.portrait.and.arrow.right",
            isEnabled: !state.isSigningOut && !state.isSwitchingProfiles,
            accessibilityID: AccessibilityID.AccountSwitcher.signOutButton
        )
    }

    private static func appEntries(for state: AccountMenuState) -> [AccountMenuEntry] {
        var entries: [AccountMenuEntry] = [
            .button(.settings, title: String(localized: "Settings…"), systemImage: "gearshape"),
        ]
        var tabEntries: [AccountMenuEntry] = state.tabs.map { tab in
            .toggle(.toggleTab(id: tab.id), title: tab.title, isOn: tab.isVisible, isEnabled: !tab.isVisible || tab.canHide)
        }
        tabEntries.append(.divider(id: "tabs"))
        tabEntries.append(.button(.customizeTabs, title: String(localized: "Customize Tabs…")))
        entries.append(.submenu(id: "tabsInBar", title: String(localized: "Tabs in Bar"), systemImage: "menubar.rectangle", entries: tabEntries))
        entries.append(.submenu(
            id: "appearance",
            title: String(localized: "Appearance"),
            systemImage: "circle.lefthalf.filled",
            entries: AppAppearance.allCases.map { appearance in
                .toggle(.appearance(appearance), title: appearance.displayName, isOn: state.appearance == appearance)
            }
        ))
        return entries
    }

    /// Refresh; then YouTube's grid zoom, or YouTube Music's Command Bar and
    /// New Playlist.
    private static func sourceEntries(for state: AccountMenuState) -> [AccountMenuEntry] {
        let refresh = AccountMenuEntry.button(
            .refresh,
            title: String(localized: "Refresh"),
            systemImage: "arrow.clockwise",
            isEnabled: state.canRefresh
        )
        switch state.source {
        case .video:
            var entries: [AccountMenuEntry] = [
                refresh,
                .button(.zoomIn, title: String(localized: "Zoom In"), systemImage: "plus.magnifyingglass", isEnabled: state.canZoomIn),
                .button(.zoomOut, title: String(localized: "Zoom Out"), systemImage: "minus.magnifyingglass", isEnabled: state.canZoomOut),
            ]
            // The watch page's lyrics: the panel comes in once they're found.
            switch state.lyrics {
            case .canFind, .searching:
                entries.append(.button(
                    .findLyrics,
                    title: String(localized: "Find Lyrics"),
                    systemImage: "quote.bubble",
                    isEnabled: state.lyrics == .canFind
                ))
            case .canSearchAgain:
                entries.append(.button(.findLyrics, title: String(localized: "Find Lyrics"), systemImage: "quote.bubble"))
                entries.append(.button(.searchLyricsAgain, title: String(localized: "Search Again…"), systemImage: "magnifyingglass"))
            case nil:
                break
            }
            return entries
        case .music:
            var entries: [AccountMenuEntry] = [refresh]
            if state.supportsCommandBar {
                entries.append(.button(
                    .commandBar,
                    title: String(localized: "Command Bar"),
                    systemImage: "sparkles",
                    accessibilityID: AccessibilityID.MainWindow.aiButton
                ))
            }
            if state.canCreatePlaylist {
                entries.append(.button(.newPlaylist, title: String(localized: "New Playlist…"), systemImage: "plus.rectangle.on.rectangle"))
            }
            return entries
        }
    }
}

// MARK: - AccountMenuButton

/// The account avatar at the toolbar's trailing end; a click opens the
/// account menu. Signed out, it's a person icon whose menu offers Sign In.
struct AccountMenuButton: View {
    let state: AccountMenuState
    let perform: (AccountMenuAction) -> Void

    var body: some View {
        Menu {
            AccountMenuItems(state: self.state, perform: self.perform)
        } label: {
            AccountAvatar(account: self.state.account)
        }
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(self.helpText)
        .accessibilityLabel(self.accessibilityLabel)
        .accessibilityIdentifier(self.accessibilityIdentifier)
    }

    /// Changes whenever the label or the tooltip does.
    var labelIdentity: String {
        "\(self.accessibilityLabel)\n\(self.helpText)"
    }

    private var helpText: String {
        switch self.state.account {
        case .signedOut, .guest: String(localized: "Guest")
        case let .personal(current, _, _): current?.name ?? String(localized: "Account")
        }
    }

    private var accessibilityLabel: String {
        switch self.state.account {
        case .signedOut, .guest:
            return [String(localized: "Guest"), String(localized: "Library on this Mac")].joined(separator: ", ")
        case let .personal(current, _, _):
            guard let current else { return String(localized: "Loading account") }
            return [current.name, current.handle].compactMap(\.self).joined(separator: ", ")
        }
    }

    /// The identifiers the sidebar's profile used for the same states.
    private var accessibilityIdentifier: String {
        switch self.state.account {
        case .signedOut: AccessibilityID.SidebarProfile.loggedOutState
        case .guest, .personal(.some, _, _): AccessibilityID.SidebarProfile.profileButton
        case let .personal(nil, _, failedToLoad):
            failedToLoad ? AccessibilityID.SidebarProfile.errorState : AccessibilityID.SidebarProfile.loadingState
        }
    }
}

// MARK: - AccountMenuItems

/// The account menu's items, as menu content.
struct AccountMenuItems: View {
    let state: AccountMenuState
    let perform: (AccountMenuAction) -> Void

    var body: some View {
        ForEach(AccountMenuContent.entries(for: self.state)) { entry in
            AccountMenuEntryView(entry: entry, perform: self.perform)
        }
    }
}

// MARK: - AccountMenuEntryView

/// Draws one entry as a native menu item.
private struct AccountMenuEntryView: View {
    let entry: AccountMenuEntry
    let perform: (AccountMenuAction) -> Void

    var body: some View {
        switch self.entry {
        case let .header(title, subtitle):
            Button {} label: {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                }
            }
            .disabled(true)
        case let .button(action, title, systemImage, isEnabled, accessibilityID):
            Button {
                self.perform(action)
            } label: {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
            .disabled(!isEnabled)
            .modifier(MenuItemAccessibilityIdentifier(identifier: accessibilityID))
        case let .toggle(action, title, subtitle, isOn, isEnabled, accessibilityID):
            Toggle(isOn: Binding(get: { isOn }, set: { _ in self.perform(action) })) {
                Text(title)
                if let subtitle {
                    Text(subtitle)
                }
            }
            .disabled(!isEnabled)
            .modifier(MenuItemAccessibilityIdentifier(identifier: accessibilityID))
        case let .submenu(_, title, systemImage, entries):
            Menu {
                ForEach(entries) { AccountMenuEntryView(entry: $0, perform: self.perform) }
            } label: {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                } else {
                    Text(title)
                }
            }
        case .divider:
            Divider()
        }
    }
}

// MARK: - MenuItemAccessibilityIdentifier

private struct MenuItemAccessibilityIdentifier: ViewModifier {
    let identifier: String?

    func body(content: Content) -> some View {
        if let identifier {
            content.accessibilityIdentifier(identifier)
        } else {
            content
        }
    }
}

// MARK: - AccountAvatar

/// The current account's photo in a circle, as the sidebar's profile showed
/// it; a person symbol, on the toolbar's glass like its buttons, while
/// signed out, browsing as a guest, or loading.
struct AccountAvatar: View {
    /// The toolbar's buttons' size, so the photo lines up with them.
    static let size: CGFloat = 36

    let account: AccountMenuState.Account

    /// Whether `account` shows a photo (or its initial) rather than a symbol.
    static func showsPhoto(for account: AccountMenuState.Account) -> Bool {
        if case .personal(.some, _, _) = account {
            return true
        }
        return false
    }

    var body: some View {
        switch self.account {
        case let .personal(current?, _, _):
            if let thumbnailURL = current.thumbnailURL {
                CachedAsyncImage(url: thumbnailURL, targetSize: CGSize(width: 72, height: 72)) { image in
                    image
                        .resizable()
                        .scaledToFill()
                } placeholder: {
                    self.initialPlaceholder(for: current)
                }
                .frame(width: Self.size, height: Self.size)
                .clipShape(.circle)
                .overlay {
                    Circle().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.5)
                }
                .contentShape(.circle)
            } else {
                self.initialPlaceholder(for: current)
            }
        case .personal(nil, _, _):
            self.symbol("person.crop.circle", isDimmed: true)
        case .guest:
            self.symbol("person.crop.circle.dashed", isDimmed: false)
        case .signedOut:
            self.symbol("person.crop.circle", isDimmed: false)
        }
    }

    /// The account's first letter while its photo loads, or when it has none.
    private func initialPlaceholder(for account: UserAccount) -> some View {
        Circle()
            .fill(.quaternary)
            .frame(width: Self.size, height: Self.size)
            .overlay {
                if let initial = account.name.first {
                    Text(String(initial).uppercased())
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                } else {
                    Image(systemName: "person.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.tertiary)
                }
            }
            .contentShape(.circle)
    }

    private func symbol(_ name: String, isDimmed: Bool) -> some View {
        Image(systemName: name)
            .font(.system(size: 15, weight: .regular))
            .foregroundStyle(isDimmed ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary))
            .frame(width: Self.size, height: Self.size)
            .toolbarItemBackground()
            .contentShape(.circle)
    }
}

// MARK: - AccessibilityID.SidebarProfile

/// Kept from the sidebar's profile section, which the account menu replaces,
/// so UI tests and automation still find the account control.
extension AccessibilityID {
    enum SidebarProfile {
        static let profileButton = "sidebarProfile.profileButton"
        static let loadingState = "sidebarProfile.loading"
        static let errorState = "sidebarProfile.error"
        static let loggedOutState = "sidebarProfile.loggedOut"
    }
}

// MARK: - AccessibilityID.AccountSwitcher

extension AccessibilityID {
    enum AccountSwitcher {
        static let guestModeRow = "accountSwitcher.guestMode"
        static let signOutButton = "accountSwitcher.signOut"
        static let addAccountButton = "accountSwitcher.addAccount"
        static let moveLibraryButton = "accountSwitcher.moveLibrary"

        static func accountRow(index: Int) -> String {
            "accountSwitcher.account.\(index)"
        }
    }
}
