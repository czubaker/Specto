import AppKit
import SwiftUI

// MARK: - SettingsWindowToolbarStyle

/// Gives the Settings window the unified toolbar the main window has. A
/// Settings scene's window otherwise keeps the preferences toolbar style,
/// sized for icons over labels, which leaves the tab capsule in a tall band;
/// the scene's `windowToolbarStyle` alone isn't relied on for that.
struct SettingsWindowToolbarStyle: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView {
        StylingView()
    }

    func updateNSView(_: NSView, context _: Context) {}

    private final class StylingView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.toolbarStyle != .unified else { return }
            window.toolbarStyle = .unified
        }
    }
}
