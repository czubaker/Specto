import SwiftUI

// MARK: - ToolbarSourceSwitcher

/// Two icon buttons beside Back, ♪ for YouTube Music and ▶ for YouTube, the
/// active one on a grey pill. Shown only when the app shows both
/// experiences; the account menu and View menu switch too.
///
/// On macOS 26 it shares Back's glass capsule, after a thin divider; before
/// that it draws a capsule of its own.
struct ToolbarSourceSwitcher: View {
    static let segmentWidth: CGFloat = 32
    static let inset: CGFloat = 4
    static let spacing: CGFloat = 2
    /// The switcher's width, divider included, for the toolbar's layout.
    static var width: CGFloat {
        CGFloat(AppSource.allCases.count) * self.segmentWidth
            + CGFloat(AppSource.allCases.count - 1) * self.spacing
            + 2 * self.inset
            + (self.sharesBackCapsule ? self.dividerWidth : 0)
    }

    private static let dividerWidth: CGFloat = 9

    /// Whether the toolbar puts it in Back's glass capsule.
    private static var sharesBackCapsule: Bool {
        if #available(macOS 26.0, *) {
            return true
        }
        return false
    }

    @Environment(YouTubePlayerService.self) private var youtubePlayer
    @Environment(\.colorScheme) private var colorScheme
    @State private var settings = SettingsManager.shared
    @Namespace private var segmentNamespace

    var body: some View {
        HStack(spacing: Self.spacing) {
            if Self.sharesBackCapsule {
                Capsule()
                    .fill(Color.primary.opacity(0.16))
                    .frame(width: 1, height: 18)
                    .frame(width: Self.dividerWidth - Self.spacing, alignment: .leading)
                    .accessibilityHidden(true)
            }
            ForEach(AppSource.allCases) { source in
                self.segment(for: source)
            }
        }
        .padding(Self.inset)
        .fixedSize()
        .toolbarItemBackground()
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(AccessibilityID.SourceToggle.container)
    }

    private func segment(for source: AppSource) -> some View {
        let isSelected = self.settings.appSource == source
        return Button {
            AppSourceSwitch.select(source, youtubePlayer: self.youtubePlayer)
        } label: {
            Image(systemName: source.icon)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isSelected ? AnyShapeStyle(.primary) : AnyShapeStyle(.secondary))
                .frame(width: Self.segmentWidth, height: ToolbarTabBarLayout.pillHeight)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(Color.primary.opacity(self.colorScheme == .dark ? 0.16 : 0.08))
                            .matchedGeometryEffect(id: "selectedSource", in: self.segmentNamespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(AppSourceSwitch.title(switchingTo: source))
        .accessibilityLabel(source.displayName)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier(AccessibilityID.SourceToggle.segment(for: source))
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
        HapticService.navigation()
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

extension AccessibilityID {
    enum SourceToggle {
        static let container = "sidebar.sourceToggle"

        static func segment(for source: AppSource) -> String {
            "sidebar.sourceToggle.\(source.rawValue)"
        }
    }
}
