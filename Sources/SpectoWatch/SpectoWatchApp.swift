import SwiftUI

/// Specto for Apple Watch.
@main
struct SpectoWatchApp: App {
    @State private var services = WatchServices()
    @State private var settings = SettingsManager.shared

    init() {
        Bundle.enableAppLocalizationOverride()
    }

    var body: some Scene {
        WindowGroup {
            WatchRootView()
                .environment(self.services)
                .environment(self.services.auth)
                .environment(self.services.phone)
                .environment(self.services.player)
                .environment(\.locale, self.settings.contentLanguage.locale)
                .tint(self.settings.accentColor)
        }
    }
}
