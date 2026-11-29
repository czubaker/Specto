import SwiftUI
import Testing
@testable import Specto

@Suite("YouTube dark theme", .tags(.model))
struct YouTubeDarkThemeTests {
    @Test("True Black turns YouTube's pages black only in dark mode")
    func trueBlackOnlyInDarkMode() {
        #expect(YouTubeDarkTheme.usesTrueBlack(theme: .trueBlack, colorScheme: .dark))
        #expect(!YouTubeDarkTheme.usesTrueBlack(theme: .trueBlack, colorScheme: .light))
        #expect(!YouTubeDarkTheme.usesTrueBlack(theme: .standard, colorScheme: .dark))
        #expect(YouTubeDarkTheme.pageBaseColor(theme: .trueBlack, colorScheme: .dark) == .black)
    }

    @Test("Saved themes read back, and anything else is Standard")
    func savedThemes() {
        #expect(YouTubeDarkTheme(rawValue: "trueBlack") == .trueBlack)
        #expect(YouTubeDarkTheme(rawValue: "standard") == .standard)
        #expect(YouTubeDarkTheme(rawValue: "amoled") == nil)
    }
}
