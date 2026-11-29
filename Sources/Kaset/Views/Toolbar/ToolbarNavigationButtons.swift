import SwiftUI

// MARK: - ToolbarBackButton

/// Back, as in Finder and Safari: dimmed on a section's root page.
struct ToolbarBackButton: View {
    @State private var history = NavigationHistory.shared

    var body: some View {
        Button {
            self.history.goBack()
        } label: {
            Label(String(localized: "Back"), systemImage: "chevron.backward")
        }
        .help(String(localized: "Back"))
        .disabled(!self.history.canGoBack)
        .accessibilityIdentifier(AccessibilityID.MainWindow.backButton)
    }
}

// MARK: - ToolbarForwardButton

/// Forward: opens again what Back closed, until a new page is opened.
struct ToolbarForwardButton: View {
    @State private var history = NavigationHistory.shared

    var body: some View {
        Button {
            self.history.goForward()
        } label: {
            Label(String(localized: "Forward"), systemImage: "chevron.forward")
        }
        .help(String(localized: "Forward"))
        .disabled(!self.history.canGoForward)
        .accessibilityIdentifier(AccessibilityID.MainWindow.forwardButton)
    }
}

// MARK: - AccessibilityID.MainWindow

extension AccessibilityID.MainWindow {
    static let backButton = "mainWindow.back"
    static let forwardButton = "mainWindow.forward"
}
