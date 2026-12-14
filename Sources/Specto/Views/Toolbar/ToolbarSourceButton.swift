import SwiftUI

// MARK: - ToolbarSourceButton

/// A round toolbar button beside Search with two arrows, one left and one
/// right, on either side (`AppSource.switchSymbol`), as the tour draws it. A
/// click switches to the other source, which its title and tooltip name.
/// Shown only when the app shows both experiences; View → Switch to… and ⇧⌘Y
/// switch too.
///
/// It carries the old switcher's identifier for the segment that did the
/// same: `sidebar.sourceToggle.video` while it opens YouTube.
struct ToolbarSourceButton: View {
    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @State private var settings = SettingsManager.shared

    private var otherSource: AppSource {
        self.settings.appSource == .music ? .video : .music
    }

    var body: some View {
        let target = self.otherSource
        Button {
            AppSourceSwitch.select(target, youtubePlayer: self.youtubePlayer)
        } label: {
            Label(AppSourceSwitch.title(switchingTo: target), systemImage: AppSource.switchSymbol)
                // As dark as Search and the bell beside it.
                .foregroundStyle(.primary)
        }
        .help(AppSourceSwitch.title(switchingTo: target))
        .tourAnchor(.sourceSwitch)
        .accessibilityIdentifier(AccessibilityID.SourceToggle.segment(for: target))
    }
}

// MARK: - AppSourceSwitch

/// Switches the app between YouTube Music and YouTube, from the toolbar, the
/// account menu, and View → Switch to….
@MainActor
enum AppSourceSwitch {
    static func select(_ source: AppSource, youtubePlayer: YouTubePlayerService) {
        let settings = SettingsManager.shared
        guard settings.appSource != source, settings.appMode == .both else { return }
        if settings.appSource == .video {
            // Pause a docked video in place — don't hand it to the pop-out.
            youtubePlayer.prepareForSourceSwitch()
        }
        withAnimation(.easeInOut(duration: 0.2)) {
            settings.appSource = source
        }
        DiagnosticsLogger.ui.info("Source switched to \(source.rawValue)")
    }

    /// Switches to the source not on screen.
    static func toggle(youtubePlayer: YouTubePlayerService) {
        let current = SettingsManager.shared.appSource
        self.select(current == .music ? .video : .music, youtubePlayer: youtubePlayer)
    }

    /// "Switch to YouTube Music" or "Switch to YouTube".
    nonisolated static func title(switchingTo source: AppSource) -> String {
        source == .music ? String(localized: "Switch to YouTube Music") : String(localized: "Switch to YouTube")
    }
}

// MARK: - AccessibilityID.SourceToggle

/// The sidebar's source toggle's identifiers, kept by the toolbar's source
/// button: the one for the source the button opens.
extension AccessibilityID {
    enum SourceToggle {
        static func segment(for source: AppSource) -> String {
            "sidebar.sourceToggle.\(source.rawValue)"
        }
    }
}
