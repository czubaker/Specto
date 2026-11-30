import AppKit
import SwiftUI

// MARK: - BrowserLinkExtensions

/// The extensions that hand YouTube and YouTube Music links from a browser
/// to Specto (ADR-0059). Chrome loads its copy straight from the app bundle,
/// so a Specto update updates it too.
@MainActor
enum BrowserLinkExtensions {
    static let chromeBundleIdentifier = "com.google.Chrome"
    static let chromeExtensionFolderName = "Specto for Chrome"
    static let chromeExtensionsPage = URL(string: "chrome://extensions")

    /// The unpacked Chrome extension in Specto's resources.
    static var chromeExtensionFolder: URL? {
        guard let resources = PackageResourceLookup.bundle?.resourceURL else { return nil }
        let folder = resources
            .appendingPathComponent("BrowserExtensions", isDirectory: true)
            .appendingPathComponent(Self.chromeExtensionFolderName, isDirectory: true)
        let manifest = folder.appendingPathComponent("manifest.json")
        return FileManager.default.fileExists(atPath: manifest.path) ? folder : nil
    }

    static var chromeApplicationURL: URL? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: chromeBundleIdentifier)
    }

    /// Opens chrome://extensions in Chrome, where the user turns on
    /// developer mode and drops the extension's folder.
    static func openChromeExtensionsPage() {
        guard let page = chromeExtensionsPage, let chrome = chromeApplicationURL else { return }
        NSWorkspace.shared.open([page], withApplicationAt: chrome, configuration: NSWorkspace.OpenConfiguration()) { _, error in
            if let error {
                DiagnosticsLogger.extensions.error("Couldn't open Chrome's extensions page: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Selects the extension's folder in Finder, ready to drag into Chrome.
    static func revealChromeExtensionFolder() {
        guard let folder = chromeExtensionFolder else { return }
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    /// For Chrome's Load unpacked panel, where ⌘⇧G takes a path: the folder
    /// is inside the app, which the panel doesn't open by itself.
    static func copyChromeExtensionFolderPath() {
        guard let folder = chromeExtensionFolder else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(folder.path, forType: .string)
    }
}

// MARK: - BrowserExtensionsSection

/// Settings → Extensions → Browser Extensions: open YouTube links from other
/// apps in Specto instead of the browser.
struct BrowserExtensionsSection: View {
    @State private var isShowingChromeSetup = false

    var body: some View {
        Section {
            self.row(
                systemImage: "globe",
                name: String(localized: "Google Chrome"),
                detail: BrowserLinkExtensions.chromeApplicationURL == nil
                    ? String(localized: "Google Chrome isn’t installed.")
                    : String(localized: "Opens YouTube links in Specto instead of Chrome.")
            ) {
                Button(String(localized: "Install…")) {
                    self.isShowingChromeSetup = true
                }
                .disabled(BrowserLinkExtensions.chromeExtensionFolder == nil)
            }

            self.row(
                systemImage: "safari",
                name: String(localized: "Safari"),
                detail: String(localized: "Safari runs extensions only from apps signed with an Apple Developer ID, which Specto’s builds aren’t.")
            ) {
                Text(String(localized: "Unavailable"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        } header: {
            Text(String(localized: "Browser Extensions"))
        } footer: {
            Text(String(localized: "Opens YouTube and YouTube Music links from Discord, Notes and other apps in Specto instead of the browser."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .sheet(isPresented: self.$isShowingChromeSetup) {
            ChromeExtensionSetupView {
                self.isShowingChromeSetup = false
            }
        }
    }

    private func row(
        systemImage: String,
        name: String,
        detail: String,
        @ViewBuilder accessory: () -> some View
    ) -> some View {
        HStack(spacing: 12) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .font(.title3)
                .frame(width: 28)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(.body)
                Text(verbatim: detail)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer()

            accessory()
        }
        .padding(.vertical, 2)
    }
}

// MARK: - ChromeExtensionSetupView

/// Walks through installing the Chrome extension so it stays installed:
/// Chrome takes extensions from outside its Web Store only in developer
/// mode, from a folder it reads at every launch.
struct ChromeExtensionSetupView: View {
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            self.header

            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    self.steps
                    Divider()
                    self.keepingItWorking
                }
                .padding(.horizontal, 24)
                .padding(.bottom, 20)
            }
            .scrollBounceBehavior(.basedOnSize)

            Divider()

            HStack {
                Spacer()
                Button(String(localized: "Done"), action: self.done)
                    .compatGlassProminentButton()
                    .keyboardShortcut(.defaultAction)
            }
            .controlSize(.large)
            .buttonBorderShape(.capsule)
            .padding(.horizontal, 24)
            .padding(.vertical, 16)
        }
        .frame(width: 520, height: 640)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Image(systemName: "puzzlepiece.extension.fill")
                .font(.system(size: 26, weight: .medium))
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(.tint)
                .frame(width: 52, height: 52)
                .background(Color.accentColor.opacity(0.1), in: .rect(cornerRadius: 14))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 4) {
                Text(String(localized: "Install Specto for Chrome"))
                    .font(.title3.weight(.semibold))
                Text(String(localized: "Chrome adds extensions from outside the Chrome Web Store only in developer mode. It takes a minute, once."))
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
    }

    private var steps: some View {
        VStack(alignment: .leading, spacing: 18) {
            self.step(1, String(localized: "Open Chrome’s Extensions page and turn on Developer mode in its top-right corner.")) {
                Button(String(localized: "Open Extensions Page")) {
                    BrowserLinkExtensions.openChromeExtensionsPage()
                }
                .disabled(BrowserLinkExtensions.chromeApplicationURL == nil)
            }

            self.step(2, String(localized: "Drag the “Specto for Chrome” folder onto the Extensions page.")) {
                VStack(alignment: .leading, spacing: 8) {
                    Button(String(localized: "Show Folder in Finder")) {
                        BrowserLinkExtensions.revealChromeExtensionFolder()
                    }
                    Text(String(localized: "Or click Load unpacked, press ⌘⇧G, paste the folder’s path and click Select."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(String(localized: "Copy Folder Path")) {
                        BrowserLinkExtensions.copyChromeExtensionFolderPath()
                    }
                    .controlSize(.small)
                }
            }

            self.step(3, String(localized: "Check that “Open in Specto” is in the list with its switch on.")) {
                EmptyView()
            }

            self.step(4, String(localized: "Click a YouTube link in any app. When Chrome asks to open Specto, tick “Always allow” and click Open.")) {
                EmptyView()
            }
        }
    }

    private var keepingItWorking: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(String(localized: "To keep it working"))
                .font(.callout.weight(.semibold))

            self.note(systemImage: "switch.2", String(localized: "Leave Developer mode on: turning it off turns the extension off."))
            self.note(systemImage: "folder", String(localized: "Keep Specto in your Applications folder and don’t rename it: Chrome loads the extension from inside Specto."))
            self.note(systemImage: "exclamationmark.triangle", String(localized: "If Chrome suggests turning off developer-mode extensions, keep them."))
            self.note(systemImage: "arrow.clockwise", String(localized: "After a Specto update, restart Chrome. If the extension’s card shows an error, click its reload arrow."))
            self.note(systemImage: "pause.circle", String(localized: "To pause it, pin it from Chrome’s puzzle-piece menu and click its button."))
        }
    }

    private func step(_ number: Int, _ text: String, @ViewBuilder action: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Text(verbatim: "\(number)")
                .font(.callout.weight(.semibold).monospacedDigit())
                .foregroundStyle(.tint)
                .frame(width: 24, height: 24)
                .background(Color.accentColor.opacity(0.12), in: .circle)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 8) {
                Text(verbatim: text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                action()
            }
            Spacer(minLength: 0)
        }
    }

    private func note(systemImage: String, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: systemImage)
                .foregroundStyle(.secondary)
                .frame(width: 20)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
    }
}
