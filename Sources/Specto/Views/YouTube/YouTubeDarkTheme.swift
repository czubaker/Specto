#if os(macOS)
    import AppKit
#endif
import SwiftUI

// MARK: - YouTubeDarkTheme

/// How YouTube's pages look in dark mode: the system's dark grey, or pure
/// black for OLED displays (Settings → YouTube → Appearance).
enum YouTubeDarkTheme: String, CaseIterable, Identifiable {
    case standard
    case trueBlack

    var id: String {
        self.rawValue
    }

    var displayName: String {
        switch self {
        case .standard: String(localized: "Standard")
        case .trueBlack: String(localized: "True Black")
        }
    }
}

// MARK: - YouTube Page Background

extension View {
    /// Puts YouTube's pages on pure black in dark mode when True Black is on,
    /// under the toolbar and the player bar too; otherwise leaves the
    /// window's own background.
    func youtubePageBackground() -> some View {
        self.modifier(YouTubePageBackgroundModifier())
    }
}

// MARK: - YouTubePageBackgroundModifier

private struct YouTubePageBackgroundModifier: ViewModifier {
    @Environment(\.colorScheme) private var colorScheme
    private var settings = SettingsManager.shared

    func body(content: Content) -> some View {
        content.background {
            if YouTubeDarkTheme.usesTrueBlack(theme: self.settings.youtubeDarkTheme, colorScheme: self.colorScheme) {
                Color.black.ignoresSafeArea()
            }
        }
    }
}

extension YouTubeDarkTheme {
    static func usesTrueBlack(theme: YouTubeDarkTheme, colorScheme: ColorScheme) -> Bool {
        theme == .trueBlack && colorScheme == .dark
    }

    /// The color under YouTube's pages: black with True Black in dark mode,
    /// else the window's background.
    static func pageBaseColor(theme: YouTubeDarkTheme, colorScheme: ColorScheme) -> Color {
        #if os(macOS)
            self.usesTrueBlack(theme: theme, colorScheme: colorScheme) ? .black : Color(nsColor: .windowBackgroundColor)
        #else
            self.usesTrueBlack(theme: theme, colorScheme: colorScheme) ? .black : Color(uiColor: .systemBackground)
        #endif
    }
}
