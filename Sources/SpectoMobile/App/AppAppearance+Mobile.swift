import SwiftUI
import UIKit

extension AppAppearance {
    /// The style a window takes for this preference; unspecified keeps following the system.
    var userInterfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

extension View {
    /// Gives the app's windows the appearance chosen in the account menu (`SettingsManager`'s
    /// `appearance`, the Mac's setting). Set on the windows, it reaches every sheet and cover
    /// shown in them: the video's page, Customize, Settings. The iPhone has no control for it,
    /// so it stays System there.
    func appAppearance() -> some View {
        self.modifier(AppAppearanceOverride())
    }
}

// MARK: - AppAppearanceOverride

private struct AppAppearanceOverride: ViewModifier {
    @State private var settings = SettingsManager.shared

    func body(content: Content) -> some View {
        content.onChange(of: self.settings.appearance, initial: true) { _, appearance in
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                for window in scene.windows {
                    window.overrideUserInterfaceStyle = appearance.userInterfaceStyle
                }
            }
        }
    }
}
