import SwiftUI

/// Settings view for general app preferences.
struct GeneralSettingsView: View {
    @Environment(AuthService.self) private var authService
    @Environment(GoogleProfileManager.self) private var profileManager: GoogleProfileManager?
    @State private var settings = SettingsManager.shared
    @State private var cacheSize: String = .init(localized: "Calculating...")
    @State private var isClearing = false
    @State private var signOutFailurePresented = false

    /// The updater service for managing app updates.
    var updaterService: UpdaterService

    /// One setting does both: Specto's own language, and the language YouTube and YouTube
    /// Music answer in.
    private static var contentLanguageDescription: String {
        String(localized: "The language of Specto and of what YouTube and YouTube Music show: dates, counts, shelf titles and search results.")
    }

    var body: some View {
        @Bindable var updater = self.updaterService

        Form {
            // MARK: - Account Section

            Section {
                // Account status
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Account"))
                            .font(.headline)
                        Text(self.accountStatusText)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if self.authService.state.isLoggedIn {
                        Button(String(localized: "Sign Out")) {
                            self.startSignOut()
                        }
                        .disabled(self.profileManager?.isBusy == true)
                    }
                }
                .padding(.vertical, 4)
            } header: {
                Text(String(localized: "Account"))
            }

            // MARK: - Appearance Section

            Section {
                Picker(String(localized: "App Appearance"), selection: self.$settings.appearance) {
                    ForEach(AppAppearance.allCases) { appearance in
                        Text(appearance.displayName).tag(appearance)
                    }
                }
                .help(String(localized: "Choose light or dark mode for Specto, or match the macOS setting"))

                HStack {
                    ColorPicker(String(localized: "Accent Color"), selection: self.$settings.accentColor, supportsOpacity: false)
                    if self.settings.isUsingCustomAccent {
                        Button(String(localized: "Reset")) {
                            self.settings.resetAccentColor()
                        }
                    }
                }
            } header: {
                Text(String(localized: "Appearance"))
            }

            // MARK: - Behavior Section

            Section {
                Picker(String(localized: "Show"), selection: self.$settings.appMode) {
                    ForEach(AppMode.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .help(String(localized: "Use Specto for YouTube and YouTube Music, or only one of them."))

                // Haptic Feedback
                Toggle("Haptic Feedback", isOn: self.$settings.hapticFeedbackEnabled)
                    .help(String(localized: "Taps the Force Touch trackpad when a slider you drag reaches its end, or a swipe back goes far enough. Clicks get no extra tap."))

                // Swipe to Go Back
                Toggle(String(localized: "Swipe to Go Back"), isOn: self.$settings.swipeToGoBackEnabled)
                    .help(String(localized: "Swipe right on the trackpad to return to the previous page, using the Swipe between pages gesture from System Settings"))

                // Default Launch Page: one of YouTube Music's pages, or the tab last
                // on screen, which goes for YouTube too. With YouTube alone the choice
                // is its Home or Last Used.
                if self.settings.appMode.showsMusic {
                    Picker(String(localized: "Default Page on Launch"), selection: self.$settings.defaultLaunchPage) {
                        ForEach(SettingsManager.LaunchPage.allCases) { page in
                            Text(page.displayName).tag(page)
                        }
                    }
                } else {
                    Picker(String(localized: "Default Page on Launch"), selection: self.youtubeOnlyLaunchPage) {
                        ForEach([SettingsManager.LaunchPage.home, .lastUsed]) { page in
                            Text(page.displayName).tag(page)
                        }
                    }
                }
            } header: {
                Text(String(localized: "Behavior"))
            }

            // MARK: - Language Section

            Section {
                // Content Language
                Picker(String(localized: "Content Language"), selection: self.$settings.contentLanguage) {
                    ForEach(SettingsManager.ContentLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .help(Self.contentLanguageDescription)
            } header: {
                Text(String(localized: "Language"))
            } footer: {
                Text(Self.contentLanguageDescription)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            // MARK: - Storage Section

            Section {
                // Image Cache
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Image Cache"))
                        Text(self.cacheSize)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(self.isClearing ? String(localized: "Clearing...") : String(localized: "Clear Cache")) {
                        Task {
                            await self.clearCache()
                        }
                    }
                    .disabled(self.isClearing)
                }
                .padding(.vertical, 4)
            } header: {
                Text(String(localized: "Storage"))
            }

            #if DEBUG

                // MARK: - Debug Section

                Section {
                    Toggle(String(localized: "Use Legacy macOS 15 UI"), isOn: self.$settings.useLegacyMacOS15UI)
                        .help(String(localized: "Force macOS 15 fallback views and materials while running on macOS 26+ for compatibility debugging"))

                    Text(String(localized: "Disables Liquid Glass, the Command Bar, and Apple Intelligence UI surfaces until toggled off."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } header: {
                    Text(String(localized: "Debug"))
                }
            #endif

            // MARK: - Updates Section

            Section {
                Toggle("Automatically check for updates", isOn: $updater.automaticChecksEnabled)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(String(localized: "Software Update"))
                        if let lastCheck = self.updaterService.lastUpdateCheckDate {
                            Text("Last checked: \(lastCheck, format: .relative(presentation: .named))")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            Text(String(localized: "Never checked"))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Button(String(localized: "Check Now")) {
                        self.updaterService.checkForUpdates()
                    }
                    .disabled(!self.updaterService.canCheckForUpdates)
                }
                .padding(.vertical, 4)
            } header: {
                Text(String(localized: "Updates"))
            }

            // MARK: - About Section

            Section {
                HStack {
                    Text(String(localized: "Version"))
                    Spacer()
                    Text(self.appVersion)
                        .foregroundStyle(.secondary)
                }

                Link(destination: URL(string: "https://github.com/czubaker/Specto")!) {
                    HStack {
                        Text(String(localized: "GitHub"))
                        Spacer()
                        Image(systemName: "arrow.up.forward.square")
                            .foregroundStyle(.secondary)
                    }
                }
            } header: {
                Text(String(localized: "About"))
            }
        }
        .formStyle(.grouped)
        .alert(
            String(localized: "Sign Out Incomplete"),
            isPresented: self.$signOutFailurePresented
        ) {
            Button(String(localized: "Retry")) {
                self.startSignOut()
            }
            Button(String(localized: "OK"), role: .cancel) {}
        } message: {
            Text(
                "Specto could not remove saved sign-in data. Try signing out again before quitting.",
                comment: "Sign-out durable storage failure message"
            )
        }
        .frame(minWidth: 400, minHeight: 300)
        .localizedNavigationTitle("General")
        .task {
            await self.updateCacheSize()
        }
    }

    // MARK: - Computed Properties

    /// The launch page with YouTube alone: a YouTube Music page picked earlier reads as Home,
    /// which is what YouTube then opens on, and stays picked for when YouTube Music is back.
    private var youtubeOnlyLaunchPage: Binding<SettingsManager.LaunchPage> {
        Binding {
            self.settings.defaultLaunchPage == .lastUsed ? .lastUsed : .home
        } set: { page in
            self.settings.defaultLaunchPage = page
        }
    }

    /// Signs out as the account menu's Sign Out does: the account leaves this Mac, and another
    /// one saved here signs in afterwards (ADR-0070). A failure to remove the saved sign-in
    /// offers Retry.
    private func startSignOut() {
        Task { @MainActor in
            let didSignOut: Bool
            if let profileManager = self.profileManager {
                // Busy with another switch: its own end says how it went.
                guard !profileManager.isBusy else { return }
                didSignOut = await profileManager.signOutActiveProfile()
            } else {
                didSignOut = await self.authService.signOut()
            }
            if !didSignOut {
                self.signOutFailurePresented = true
            }
        }
    }

    private var accountStatusText: String {
        self.authService.state.isLoggedIn ? String(localized: "Signed in to YouTube") : String(localized: "Not signed in")
    }

    private var appVersion: String {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "Unknown"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? ""
        return build.isEmpty ? version : "\(version) (\(build))"
    }

    // MARK: - Actions

    private func updateCacheSize() async {
        let size = await ImageCache.shared.diskCacheSize()
        self.cacheSize = ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }

    private func clearCache() async {
        self.isClearing = true
        await ImageCache.shared.clearAllCaches()
        await self.updateCacheSize()
        self.isClearing = false
    }
}
