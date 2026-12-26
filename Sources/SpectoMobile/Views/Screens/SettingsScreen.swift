import SwiftUI

/// Settings: the account, and what holds for the whole app (ad blocking, the language, the
/// Apple Watch, the version). What belongs to one part of the app has a page of its own:
/// YouTube's settings on one, YouTube Music's on the other.
struct SettingsScreen: View {
    @Environment(AppServices.self) private var services
    @Environment(AuthService.self) private var authService
    @Environment(AccountService.self) private var accountService

    @State private var settings = SettingsManager.shared
    @State private var isSwitchingAccount = false
    @State private var signOutFailed = false
    @State private var addonSetup = AdBlockerSetup()

    var body: some View {
        @Bindable var settings = self.settings

        Form {
            self.accountSection

            Section {
                // The symbols the button that switches between the two shows.
                NavigationLink(value: MobileRoute.youtubeSettings) {
                    Label(String(localized: "YouTube"), systemImage: "play.rectangle.fill")
                }
                NavigationLink(value: MobileRoute.musicSettings) {
                    Label(String(localized: "YouTube Music"), systemImage: "music.note")
                }
            }

            // The videos kept on the device (ADR-0086). A window with the Mac's player bar has
            // no You page, so this is where the list is found there.
            Section {
                NavigationLink(value: MobileRoute.downloads) {
                    Label(String(localized: "Downloads"), systemImage: "arrow.down.circle")
                }
            }

            AddonsSection(setup: self.addonSetup)

            Section(String(localized: "Language")) {
                Picker(String(localized: "Content Language"), selection: $settings.contentLanguage) {
                    ForEach(SettingsManager.ContentLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
            }

            if self.services.watchLink.isWatchAppInstalled {
                Section {
                    Button(String(localized: "Send Sign-In to Apple Watch")) {
                        Task { await self.services.watchLink.sendSession() }
                    }
                } header: {
                    Text(String(localized: "Apple Watch"))
                } footer: {
                    if let sentAt = self.services.watchLink.lastSentAt {
                        Text(String(localized: "Last sent \(sentAt.formatted(date: .abbreviated, time: .shortened))."))
                    }
                }
            }

            ImageCacheSection()

            Section(String(localized: "About")) {
                LabeledContent(String(localized: "Version"), value: Self.versionText)
            }
        }
        // Rows that come and go (an account signed in, the ad blocker installed) move the
        // others aside rather than jump.
        .animation(.smooth(duration: 0.3), value: self.authService.hasPersonalAccount)
        .animation(.smooth(duration: 0.3), value: self.addonSetup.installed != nil)
        .navigationTitle(String(localized: "Settings"))
        .adBlockerSetup(self.addonSetup, player: self.services.player)
        .navigationBarTitleDisplayMode(.inline)
        .alert(String(localized: "Sign Out Incomplete"), isPresented: self.$signOutFailed) {
            // As the Mac's: the sign-out is tried again from here.
            Button(String(localized: "Retry")) {
                Task {
                    self.signOutFailed = await self.authService.signOut() == false
                }
            }
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text(
                "Specto could not remove saved sign-in data. Try signing out again before quitting.",
                comment: "Sign-out durable storage failure message"
            )
        }
    }

    private var accountSection: some View {
        Section(String(localized: "Account")) {
            if self.authService.hasPersonalAccount {
                ForEach(self.accountService.accounts) { account in
                    Button {
                        self.switchAccount(to: account)
                    } label: {
                        HStack(spacing: 12) {
                            ChannelAvatar(url: account.thumbnailURL, size: 34)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(account.name)
                                if let handle = account.handle {
                                    Text(handle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            if account.id == self.accountService.currentAccount?.id {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                                    .accessibilityHidden(true)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .disabled(self.isSwitchingAccount)
                    .accessibilityAddTraits(account.id == self.accountService.currentAccount?.id ? .isSelected : [])
                }
                Button(String(localized: "Sign Out"), role: .destructive) {
                    Task {
                        if await !self.authService.signOut() {
                            self.signOutFailed = true
                        }
                    }
                }
            } else {
                Button(String(localized: "Sign in with Google")) {
                    self.authService.startLogin()
                }
            }
        }
    }

    private func switchAccount(to account: UserAccount) {
        guard account.id != self.accountService.currentAccount?.id, !self.isSwitchingAccount else { return }
        self.isSwitchingAccount = true
        Task {
            defer { self.isSwitchingAccount = false }
            do {
                try await self.accountService.switchAccount(to: account)
                self.services.player.reloadCurrentVideoForIdentitySwitch()
                self.services.resetForAccountChange()
            } catch {
                YouTubeVideoActions.shared.showToast(
                    message: String(localized: "Failed to switch account. Please try again."),
                    isError: true
                )
            }
        }
    }

    private static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}
