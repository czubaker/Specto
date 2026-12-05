import AppKit
import SwiftUI
import UniformTypeIdentifiers

// MARK: - LibraryTransferSheet

/// Move Library, from the account menu (ADR-0072): the Guest's library to and
/// from a file, in from Google Takeout, and between the Guest and the
/// signed-in Google account.
struct LibraryTransferSheet: View {
    @State var model: LibraryTransferViewModel
    /// The signed-in Google account's name, for its section.
    let accountName: String?

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text(String(localized: "Move Library"))
                    .font(.headline)
                Spacer()
                Button {
                    self.dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .disabled(self.model.isWorking)
                .accessibilityLabel(String(localized: "Close"))
            }
            .padding()

            Divider()

            Form {
                Section {
                    Text(String(localized: "The Guest keeps its library on this Mac. Save it to a file, bring in a file or a Google Takeout export, or trade with your Google account."))
                        .foregroundStyle(.secondary)
                }

                Section {
                    ForEach(LibraryTransferCountRow.rows(for: self.model.guestCounts)) { row in
                        LabeledContent(row.title, value: row.value, format: .number)
                    }
                } header: {
                    Text(String(localized: "Library on this Mac"))
                }

                self.fileSection
                self.takeoutSection
                if self.model.hasGoogleAccount {
                    self.accountSection
                }
                if self.model.isWorking {
                    self.progressSection
                } else if let outcome = self.model.outcome {
                    Section {
                        LibraryTransferOutcomeView(outcome: outcome)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 520, height: 660)
        .interactiveDismissDisabled(self.model.isWorking)
        .alert(
            String(localized: "Add the Guest’s Library to \(self.accountName ?? "")?"),
            isPresented: Binding(
                get: { self.model.pendingUpload != nil },
                set: {
                    if !$0 {
                        self.model.cancelUpload()
                    }
                }
            ),
            presenting: self.model.pendingUpload
        ) { pending in
            // The plan comes with the alert, so clearing the binding first
            // can't drop it.
            Button(String(localized: "Add to Account")) {
                self.model.confirmUpload(pending)
            }
            Button(String(localized: "Cancel"), role: .cancel) {
                self.model.cancelUpload()
            }
        } message: { _ in
            Text(String(localized: "Specto likes, saves, and subscribes on YouTube to match the Guest, and creates the Guest’s playlists there as private playlists. Dislikes and history stay on this Mac, and the Guest keeps its library. YouTube can only undo this item by item."))
        }
    }

    // MARK: Sections

    private var fileSection: some View {
        Section {
            HStack {
                Button(String(localized: "Export Library…")) {
                    self.chooseExportDestination()
                }
                Button(String(localized: "Import Library…")) {
                    self.chooseLibraryFile()
                }
            }
            .disabled(self.model.isWorking)
        } header: {
            Text(String(localized: "Library File"))
        } footer: {
            Text(String(localized: "A library file holds the Guest’s likes, playlists, subscriptions, Watch Later, and history. Importing adds what the Guest doesn’t have yet."))
                .foregroundStyle(.secondary)
        }
    }

    private var takeoutSection: some View {
        Section {
            Picker(String(localized: "Playlists"), selection: self.$model.takeoutDestination) {
                Text(String(localized: "YouTube Music")).tag(TakeoutImporter.PlaylistDestination.music)
                Text(String(localized: "YouTube")).tag(TakeoutImporter.PlaylistDestination.video)
            }
            Button(String(localized: "Import Takeout…")) {
                self.chooseTakeoutFolder()
            }
            .disabled(self.model.isWorking)
        } header: {
            Text(verbatim: "Google Takeout")
        } footer: {
            Text(String(localized: "Unzip the export first, then choose its folder. Specto reads subscriptions, playlists, music library songs, and watch history saved as JSON."))
                .foregroundStyle(.secondary)
        }
    }

    private var accountSection: some View {
        Section {
            HStack {
                Button(String(localized: "Copy to the Guest")) {
                    self.model.copyFromGoogle()
                }
                .disabled(!self.model.canCopyFromGoogle)
                // The confirmation names the account, so it waits for the name.
                Button(String(localized: "Add Guest Library…")) {
                    self.model.prepareUpload()
                }
                .disabled(!self.model.canSendToGoogle || self.accountName == nil)
            }
        } header: {
            Text(verbatim: self.accountName ?? "Google")
        } footer: {
            Text(String(localized: "Copying reads this account’s likes, playlists, and subscriptions into the Guest’s library. Adding sends the Guest’s to this account."))
                .foregroundStyle(.secondary)
        }
    }

    private var progressSection: some View {
        Section {
            HStack(spacing: 12) {
                if let total = self.model.progressTotal, total > 0 {
                    ProgressView(value: Double(self.model.progress), total: Double(total))
                    Text(verbatim: "\(self.model.progress) / \(total)")
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView()
                        .controlSize(.small)
                    if self.model.progress > 0 {
                        Text(self.model.progress, format: .number)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                }
                Button(String(localized: "Stop")) {
                    self.model.stop()
                }
            }
        }
    }

    // MARK: Panels

    // `beginSheetModal` is unreliable from SwiftUI sheets, as the extensions
    // pane found, so the panels run modally.

    private func chooseExportDestination() {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.json]
        panel.nameFieldStringValue = GuestLibraryArchive.suggestedFileName(on: Date())
        panel.canCreateDirectories = true
        panel.level = .modalPanel
        guard panel.runModal() == .OK, let url = panel.url else { return }
        self.model.exportLibrary(to: url)
    }

    private func chooseLibraryFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        panel.level = .modalPanel
        guard panel.runModal() == .OK, let url = panel.url else { return }
        self.model.importLibrary(from: url)
    }

    private func chooseTakeoutFolder() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json, .commaSeparatedText, .html]
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.level = .modalPanel
        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        self.model.importTakeout(from: panel.urls)
    }
}

// MARK: - LibraryTransferCountRow

/// One kind of item and how many there are, labeled as the app's sections are.
struct LibraryTransferCountRow: Identifiable, Equatable {
    let id: String
    let title: String
    let value: Int

    static func rows(for counts: GuestLibraryCounts) -> [LibraryTransferCountRow] {
        [
            Self(id: "likedSongs", title: String(localized: "Liked Music"), value: counts.likedSongs),
            Self(id: "playlists", title: String(localized: "Playlists"), value: counts.playlists),
            Self(id: "albums", title: String(localized: "Albums"), value: counts.albums),
            Self(id: "artists", title: String(localized: "Artists"), value: counts.artists),
            Self(id: "podcasts", title: String(localized: "Podcasts"), value: counts.podcasts),
            Self(id: "likedVideos", title: String(localized: "Liked Videos"), value: counts.likedVideos),
            Self(id: "watchLater", title: String(localized: "Watch Later"), value: counts.watchLater),
            Self(id: "channels", title: String(localized: "Channels"), value: counts.channels),
            Self(id: "history", title: String(localized: "History"), value: counts.history),
        ]
    }
}

// MARK: - LibraryTransferOutcomeView

/// What the last import, export, copy, or transfer did.
private struct LibraryTransferOutcomeView: View {
    let outcome: LibraryTransferViewModel.Outcome

    var body: some View {
        switch self.outcome {
        case let .added(counts, changed, failures, hasHTMLHistory):
            if counts.isEmpty {
                Text(changed ? String(localized: "The Guest’s library was updated.") : String(localized: "Nothing new to add."))
            } else {
                Text(String(localized: "Added to the Guest’s library:"))
                ForEach(LibraryTransferCountRow.rows(for: counts).filter { $0.value > 0 }) { row in
                    LabeledContent(row.title, value: row.value, format: .number)
                }
            }
            if failures > 0 {
                Text(String(localized: "Failed: \(failures)"))
                    .foregroundStyle(.secondary)
            }
            if hasHTMLHistory {
                Text(String(localized: "History saved as HTML isn’t read. Export it from Takeout as JSON to bring it in."))
                    .foregroundStyle(.secondary)
            }
        case .exported:
            Text(String(localized: "Library exported."))
        case let .sent(result):
            Text(String(localized: "Sent: \(result.sent)"))
            if result.failed > 0 {
                Text(String(localized: "Failed: \(result.failed)"))
                    .foregroundStyle(.secondary)
            }
            switch result.outcome {
            case .finished:
                EmptyView()
            case .stopped:
                Text(String(localized: "Stopped before finishing."))
                    .foregroundStyle(.secondary)
            case .signInRequired:
                Text(String(localized: "Sign in again to send the rest."))
                    .foregroundStyle(.secondary)
            case let .playlistMayExist(title):
                Text(String(localized: "The connection dropped while “\(title)” was being created, so it may already be on YouTube. Specto won’t send it again. Check your playlists on YouTube, then add the Guest’s library again for the rest."))
                    .foregroundStyle(.secondary)
            }
        case .stopped:
            Text(String(localized: "Stopped before finishing."))
        case let .failed(failure):
            Text(Self.message(for: failure))
        }
    }

    static func message(for failure: LibraryTransferViewModel.Failure) -> String {
        switch failure {
        case .notALibraryFile:
            String(localized: "This isn’t a Specto library file.")
        case .newerVersion:
            String(localized: "This library file is from a newer version of Specto.")
        case .libraryReadOnly:
            String(localized: "The Guest’s library can’t be changed now, because its file on this Mac couldn’t be read.")
        case .libraryUnreadable:
            String(localized: "The Guest’s library can’t be exported now, because its file on this Mac couldn’t be read.")
        case .nothingFound:
            String(localized: "No YouTube data was found in what you chose.")
        case .nothingToSend:
            String(localized: "Nothing new to add.")
        case .signInRequired:
            String(localized: "Sign in again to copy this account’s library.")
        case let .other(message):
            message
        }
    }
}
