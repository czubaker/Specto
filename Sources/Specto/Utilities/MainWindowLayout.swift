import AppKit

// MARK: - MainWindowLayout

/// Shared sizing contract for Specto's primary app window.
///
/// SwiftUI's `.frame(minWidth:minHeight:)` documents the layout floor for the
/// view hierarchy, while this helper applies the same floor to the underlying
/// `NSWindow` so live resizing and restored autosaved frames cannot shrink the
/// window below the point where the sidebar/player controls remain usable.
enum MainWindowLayout {
    /// The main window's SwiftUI scene identifier; it stays when the title changes.
    static let sceneIdentifier = "main"
    static let autosaveName = "SpectoMainWindow"
    static let windowTitle = "Specto"
    /// The content's floor: with the 52-point toolbar above it the window can
    /// get as small as 640 × 392, a quarter of the smallest MacBook screen
    /// (1440 × 900 points) less the menu bar, a Dock at the bottom and tiling
    /// gaps. So the window tiles 2 × 2 with three other apps, or takes half
    /// the screen.
    static let minimumWidth: CGFloat = 640
    static let minimumHeight: CGFloat = 340
    static let defaultWidth: CGFloat = 1100
    static let defaultHeight: CGFloat = 760
    /// Shared top inset for the Music command bar and YouTube Ask panel.
    static let aiTaskSurfaceTopPadding: CGFloat = 72

    static var minimumContentSize: NSSize {
        NSSize(width: minimumWidth, height: minimumHeight)
    }

    /// Returns true for windows that are known to be the primary app window.
    static func isPrimaryWindowIdentity(
        title: String,
        frameAutosaveName: String,
        identifier: String? = nil
    ) -> Bool {
        identifier == self.sceneIdentifier
            || frameAutosaveName == self.sceneIdentifier
            || frameAutosaveName == self.autosaveName
            || title == self.windowTitle
    }

    @MainActor
    static func isPrimaryWindow(_ window: NSWindow) -> Bool {
        self.isPrimaryWindowIdentity(
            title: window.title,
            frameAutosaveName: window.frameAutosaveName,
            identifier: window.identifier?.rawValue
        )
    }

    /// Applies the primary-window sizing contract to an AppKit window.
    @MainActor
    static func configure(_ window: NSWindow) {
        guard self.isPrimaryWindow(window) else { return }

        self.configureKnownPrimaryWindow(window)
    }

    /// Applies the primary-window contract when the caller already owns the
    /// main SwiftUI scene and does not need title-based discovery.
    @MainActor
    static func configureKnownPrimaryWindow(_ window: NSWindow) {
        if window.frameAutosaveName.isEmpty {
            window.setFrameAutosaveName(self.autosaveName)
        }

        window.contentMinSize = self.minimumContentSize
        self.expandIfNeeded(window)
    }

    /// Pure clamp used by both AppKit configuration and tests.
    static func clampedContentSize(_ contentSize: NSSize) -> NSSize {
        NSSize(
            width: max(contentSize.width, self.minimumWidth),
            height: max(contentSize.height, self.minimumHeight)
        )
    }

    @MainActor
    private static func expandIfNeeded(_ window: NSWindow) {
        let currentFrame = window.frame
        let currentContentSize = window.contentRect(forFrameRect: currentFrame).size
        let clampedContentSize = Self.clampedContentSize(currentContentSize)

        guard clampedContentSize.width > currentContentSize.width
            || clampedContentSize.height > currentContentSize.height
        else { return }

        let clampedFrameSize = window.frameRect(
            forContentRect: NSRect(origin: .zero, size: clampedContentSize)
        ).size
        var clampedFrame = currentFrame
        clampedFrame.size = clampedFrameSize
        // Keep the titlebar/top edge anchored when expanding a stale restored
        // frame, so the window does not jump downward on launch/reopen.
        clampedFrame.origin.y = currentFrame.maxY - clampedFrameSize.height

        let constrainedFrame = window.constrainFrameRect(clampedFrame, to: window.screen)
        window.setFrame(constrainedFrame, display: true)
    }
}
