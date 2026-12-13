import Foundation
import os
import WebKit

// MARK: - ManagedExtension

/// A user-managed web extension entry.
struct ManagedExtension: Codable, Identifiable, Equatable {
    /// Stable identifier (UUID string).
    let id: String

    /// Display name shown in the Extensions settings UI.
    var name: String

    /// Whether this extension is currently enabled.
    var isEnabled: Bool

    /// Path to the local copy of the extension in Application Support.
    var relativePath: String

    /// The options page path from manifest.json (e.g. "options.html")
    var optionsPath: String?

    /// The popup path from manifest.json (e.g. "popup.html")
    var popupPath: String?

    /// Local security-scoped bookmark for the cloned folder (needed for some sandbox processes)
    var localBookmark: Data?

    /// Required access explicitly approved by the user; absent for legacy entries.
    var approvedPermissions: ExtensionPermissions?

    /// The addon this entry installs (`Addon.rawValue`); nil for an extension
    /// the user added from a folder. Kept raw so an unknown addon from a
    /// newer version doesn't fail decoding the whole list.
    var addonID: String?

    /// The addon's release, as its project tags it.
    var version: String?

    /// The addon's next release, once it has been downloaded and waits beside the
    /// installed one (`ExtensionsManager.stageUpdate`).
    var pendingUpdate: PendingUpdate?

    /// A downloaded release that has not replaced the installed one yet.
    struct PendingUpdate: Codable, Equatable {
        /// The release, as its project tags it.
        var version: String

        /// It asks for other access than the user approved, so it waits for a review
        /// instead of the next launch.
        var needsReview: Bool

        /// What that review approved; it becomes the extension's approval with the update.
        var approvedPermissions: ExtensionPermissions?
    }

    var addon: Addon? {
        self.addonID.flatMap(Addon.init(rawValue:))
    }

    init(id: String = UUID().uuidString,
         name: String,
         isEnabled: Bool,
         relativePath: String,
         optionsPath: String? = nil,
         popupPath: String? = nil,
         localBookmark: Data? = nil,
         approvedPermissions: ExtensionPermissions? = nil,
         addonID: String? = nil,
         version: String? = nil,
         pendingUpdate: PendingUpdate? = nil)
    {
        self.id = id
        self.name = name
        self.isEnabled = isEnabled
        self.relativePath = relativePath
        self.optionsPath = optionsPath
        self.popupPath = popupPath
        self.localBookmark = localBookmark
        self.approvedPermissions = approvedPermissions
        self.addonID = addonID
        self.version = version
        self.pendingUpdate = pendingUpdate
    }
}

extension ManagedExtension.PendingUpdate {
    /// What Settings says about a waiting update.
    var statusText: String {
        self.needsReview
            ? String(localized: "Version \(self.version) asks for different access and waits for your review.")
            : String(localized: "Version \(self.version) will be used the next time Specto opens.")
    }
}

// MARK: - ExtensionsManager

/// Manages the list of user-installed web extensions.
///
/// Extensions are persisted as JSON in Application Support. Directory access
/// is protected by security-scoped bookmarks so it survives app restarts.
@MainActor
@Observable
final class ExtensionsManager {
    static let shared = ExtensionsManager()

    // Security-scoped bookmarks belong to the macOS sandbox. On iPhone and iPad
    // a bookmark into the app's own container needs no scope.
    #if os(macOS)
        private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = .withSecurityScope
        private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = .withSecurityScope
    #else
        private static let bookmarkCreationOptions: URL.BookmarkCreationOptions = []
        private static let bookmarkResolutionOptions: URL.BookmarkResolutionOptions = []
    #endif

    private let logger = DiagnosticsLogger.extensions
    private let persistenceURL: URL?

    /// All managed extensions, in display order.
    private(set) var extensions: [ManagedExtension] = []

    private static var defaultPersistenceURL: URL? {
        guard let appSupport = FileManager.default.urls(
            for: .applicationSupportDirectory,
            in: .userDomainMask
        ).first else { return nil }
        return appSupport
            .appendingPathComponent("Specto", isDirectory: true)
            .appendingPathComponent("extensions.json")
    }

    private var managedExtensionsDirectoryURL: URL? {
        self.persistenceURL?
            .deletingLastPathComponent()
            .appendingPathComponent("ManagedExtensions", isDirectory: true)
    }

    init(persistenceURL: URL? = ExtensionsManager.defaultPersistenceURL) {
        self.persistenceURL = persistenceURL
        let loaded = Self.load(from: persistenceURL)
        self.extensions = loaded
        for index in self.extensions.indices where self.extensions[index].approvedPermissions == nil {
            self.extensions[index].isEnabled = false
        }
        if self.extensions != loaded {
            self.save()
        }
    }

    // MARK: - Persistence

    private static func load(from persistenceURL: URL?) -> [ManagedExtension] {
        guard let url = persistenceURL,
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([ManagedExtension].self, from: data)
        else {
            return []
        }
        return decoded
    }

    private func save() {
        do {
            try self.persist()
        } catch {
            self.logger.error("Failed to save extensions list: \(error.localizedDescription)")
        }
    }

    private func persist() throws {
        guard let url = self.persistenceURL else { return }
        let dir = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let data = try JSONEncoder().encode(self.extensions)
        try data.write(to: url, options: .atomic)
    }

    // MARK: - Public API

    /// Returns the resolved `URL`s for all enabled extensions, in order.
    /// Starts security-scoped access — call `stopAllAccess()` when done.
    func resolvedURLs() -> [(id: String, url: URL)] {
        var result: [(id: String, url: URL)] = []

        for ext in self.extensions where ext.isEnabled && ext.approvedPermissions != nil {
            if let resource = self.resolvedResource(for: ext) {
                result.append((id: ext.id, url: resource.url))
            }
        }

        return result
    }

    private func resolvedResource(for ext: ManagedExtension) -> (url: URL, accessingScope: Bool)? {
        guard let base = self.managedExtensionsDirectoryURL else { return nil }
        if let bookmarkData = ext.localBookmark {
            var isStale = false
            if let resolved = try? URL(resolvingBookmarkData: bookmarkData, options: Self.bookmarkResolutionOptions, relativeTo: nil, bookmarkDataIsStale: &isStale),
               resolved.startAccessingSecurityScopedResource()
            {
                return (resolved, true)
            }
        }
        let url = base.appendingPathComponent(ext.relativePath)
        return FileManager.default.fileExists(atPath: url.path) ? (url, false) : nil
    }

    /// Parses resources without loading an extension context or executing its scripts.
    func permissionReview(id: String) async throws -> ExtensionPermissionReview {
        guard let ext = self.extensions.first(where: { $0.id == id }),
              let resource = self.resolvedResource(for: ext)
        else { throw ExtensionConsentError.unavailable }
        defer {
            if resource.accessingScope {
                resource.url.stopAccessingSecurityScopedResource()
            }
        }
        let webExtension = try await WKWebExtension(resourceBaseURL: resource.url)
        return ExtensionPermissionReview(id: ext.id, name: ext.name, permissions: ExtensionPermissions(webExtension: webExtension))
    }

    func approveExtension(_ review: ExtensionPermissionReview) async throws {
        let currentReview = try await self.permissionReview(id: review.id)
        guard currentReview.permissions == review.permissions else {
            self.invalidateApproval(id: review.id)
            throw ExtensionConsentError.accessChanged
        }
        guard let index = self.extensions.firstIndex(where: { $0.id == review.id }) else {
            throw ExtensionConsentError.unavailable
        }
        let previous = self.extensions[index]
        self.extensions[index].approvedPermissions = review.permissions
        self.extensions[index].isEnabled = true
        // An approval that isn't saved is lost on restart, and the extension stays off, so
        // report the failure instead of telling the user to restart.
        do {
            try self.persist()
        } catch {
            self.extensions[index] = previous
            self.logger.error("Failed to save extension approval: \(error.localizedDescription)")
            throw error
        }
    }

    /// Must succeed before granting permissions or loading the parsed extension.
    func allowsLoading(_ permissions: ExtensionPermissions, id: String) -> Bool {
        guard let ext = self.extensions.first(where: { $0.id == id }), ext.isEnabled else { return false }
        guard ext.approvedPermissions == permissions else {
            self.invalidateApproval(id: id)
            return false
        }
        return true
    }

    private func invalidateApproval(id: String) {
        guard let index = self.extensions.firstIndex(where: { $0.id == id }) else { return }
        self.extensions[index].approvedPermissions = nil
        self.extensions[index].isEnabled = false
        self.save()
    }

    /// Stops security-scoped access for all currently resolved extensions (obsolete).
    func stopAllAccess() {}

    /// Adds an extension from a directory URL chosen by the user.
    /// Creates a security-scoped bookmark for persistent access.
    /// Adds an extension from a folder containing manifest.json.
    /// Analyzes the manifest structure before attempting to copy.
    @discardableResult
    func addExtension(at url: URL, addon: Addon? = nil, version: String? = nil) throws -> String {
        // 1. Analyze the manifest first
        let manifestURL = url.appendingPathComponent("manifest.json")
        guard FileManager.default.fileExists(atPath: manifestURL.path) else {
            throw NSError(domain: "ExtensionsManager", code: 1, userInfo: [NSLocalizedDescriptionKey: "manifest.json not found in the selected folder."])
        }

        let accessingSource = url.startAccessingSecurityScopedResource()
        defer {
            if accessingSource {
                url.stopAccessingSecurityScopedResource()
            }
        }

        guard let data = try? Data(contentsOf: manifestURL),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else {
            throw NSError(domain: "ExtensionsManager", code: 2, userInfo: [NSLocalizedDescriptionKey: "Could not read or parse manifest.json."])
        }

        // 2. Extract metadata
        let manifestName = (manifest["name"] as? String) ?? url.lastPathComponent
        // An addon's manifest names it through a locale message, and its
        // unpacked folder has a temporary name, so it goes by its own.
        let name = addon?.name ?? (manifestName.hasPrefix("__MSG_") ? url.lastPathComponent : manifestName)
        let manifestVersion = (manifest["manifest_version"] as? Int) ?? 0

        let (optionsPath, popupPath) = Self.pagePaths(in: manifest)

        self.logger.info("Manifest Analysis: Name=\(name), V\(manifestVersion), Options=\(optionsPath ?? "none"), Popup=\(popupPath ?? "none")")

        // 3. Perform Copy
        guard let extensionsDir = self.managedExtensionsDirectoryURL else {
            throw NSError(domain: "ExtensionsManager", code: 3, userInfo: [NSLocalizedDescriptionKey: "Could not determine the extensions storage location."])
        }
        try FileManager.default.createDirectory(at: extensionsDir, withIntermediateDirectories: true)

        let relativePath = UUID().uuidString
        let destURL = extensionsDir.appendingPathComponent(relativePath, isDirectory: true)

        try FileManager.default.copyItem(at: url, to: destURL)

        // 4. Persistence
        let localBookmark = try? destURL.bookmarkData(options: Self.bookmarkCreationOptions, includingResourceValuesForKeys: nil, relativeTo: nil)

        let entry = ManagedExtension(
            id: relativePath,
            name: name,
            isEnabled: false,
            relativePath: relativePath,
            optionsPath: optionsPath,
            popupPath: popupPath,
            localBookmark: localBookmark,
            addonID: addon?.rawValue,
            version: version
        )
        self.extensions.append(entry)
        self.save()
        self.logger.info("Successfully installed extension: \(name)")
        return entry.id
    }

    /// The options and popup pages a manifest names.
    private static func pagePaths(in manifest: [String: Any]) -> (options: String?, popup: String?) {
        let options: String? = if let optionsUI = manifest["options_ui"] as? [String: Any] {
            optionsUI["page"] as? String
        } else {
            manifest["options_page"] as? String
        }
        let action = (manifest["action"] as? [String: Any]) ?? (manifest["browser_action"] as? [String: Any])
        return (options, action?["default_popup"] as? String)
    }

    /// Removes an extension and the data it stored, as if it had never
    /// been added.
    func removeExtensionAndData(id: String) async {
        self.removeExtension(id: id)
        await WebKitManager.shared.removeExtensionData(forExtensionId: id)
    }

    /// Removes an extension by its ID.
    func removeExtension(id: String) {
        guard let index = self.extensions.firstIndex(where: { $0.id == id }) else { return }
        let ext = self.extensions[index]
        if let extensionsDir = self.managedExtensionsDirectoryURL {
            let destURL = extensionsDir.appendingPathComponent(ext.relativePath)
            try? FileManager.default.removeItem(at: destURL)
        }
        if let staged = self.stagedUpdateURL(for: ext) {
            try? FileManager.default.removeItem(at: staged)
        }

        self.extensions.remove(at: index)
        self.save()
        self.removeStorageIfEmpty()
    }

    /// With the last extension gone, deletes the empty list and folder too,
    /// so Application Support is as it was before any was added.
    private func removeStorageIfEmpty() {
        guard self.extensions.isEmpty else { return }
        if let url = self.persistenceURL {
            try? FileManager.default.removeItem(at: url)
        }
        if let directory = self.managedExtensionsDirectoryURL,
           (try? FileManager.default.contentsOfDirectory(atPath: directory.path))?.isEmpty == true
        {
            try? FileManager.default.removeItem(at: directory)
        }
    }

    /// Disables an extension. Enabling requires an explicit permission review.
    func disableExtension(id: String) {
        guard let idx = self.extensions.firstIndex(where: { $0.id == id }) else { return }
        self.extensions[idx].isEnabled = false
        self.save()
    }

    // MARK: - Updates

    /// Where an extension's downloaded update waits: beside the extension's own folder.
    private func stagedUpdateURL(for ext: ManagedExtension) -> URL? {
        self.managedExtensionsDirectoryURL?
            .appendingPathComponent("\(ext.relativePath).update", isDirectory: true)
    }

    /// Keeps a copy of `folder` as the extension's next version.
    ///
    /// A running extension's files are never changed under it: the copy takes the installed
    /// one's place before extensions load at the next launch (`applyStagedUpdates`). An update
    /// that asks for other access than the user approved waits for a review of its own instead
    /// (`approveStagedUpdate`), and the installed version keeps running until then.
    func stageUpdate(id: String, from folder: URL, version: String) async throws {
        let webExtension = try await WKWebExtension(resourceBaseURL: folder)
        let permissions = ExtensionPermissions(webExtension: webExtension)
        guard let index = self.extensions.firstIndex(where: { $0.id == id }),
              let staged = self.stagedUpdateURL(for: self.extensions[index])
        else { throw ExtensionConsentError.unavailable }

        // An update that already waits gives up its record before its folder is written over.
        // Closed in the middle of the copy, the app would otherwise take the half-copied
        // folder at the next launch for that earlier update, under its version and its approval.
        if self.extensions[index].pendingUpdate != nil {
            self.extensions[index].pendingUpdate = nil
            try self.persist()
        }
        try? FileManager.default.removeItem(at: staged)
        try FileManager.default.copyItem(at: folder, to: staged)

        let previous = self.extensions[index]
        let approved = previous.approvedPermissions
        self.extensions[index].pendingUpdate = ManagedExtension.PendingUpdate(
            version: version,
            needsReview: approved != nil && approved != permissions
        )
        do {
            try self.persist()
        } catch {
            self.extensions[index] = previous
            try? FileManager.default.removeItem(at: staged)
            throw error
        }
        self.logger.info("Update \(version, privacy: .public) of \(previous.name, privacy: .public) is waiting")
    }

    /// What a waiting update would be able to do, for the review it needs.
    func stagedUpdateReview(id: String) async throws -> ExtensionPermissionReview {
        guard let ext = self.extensions.first(where: { $0.id == id }), ext.pendingUpdate != nil,
              let staged = self.stagedUpdateURL(for: ext),
              FileManager.default.fileExists(atPath: staged.appendingPathComponent("manifest.json").path)
        else { throw ExtensionConsentError.unavailable }
        let webExtension = try await WKWebExtension(resourceBaseURL: staged)
        return ExtensionPermissionReview(
            id: ext.id,
            name: ext.name,
            permissions: ExtensionPermissions(webExtension: webExtension),
            isUpdate: true
        )
    }

    /// Lets a waiting update in with the access the user just reviewed. It takes effect at the
    /// next launch, like any update.
    func approveStagedUpdate(_ review: ExtensionPermissionReview) async throws {
        let currentReview = try await self.stagedUpdateReview(id: review.id)
        guard currentReview.permissions == review.permissions else {
            throw ExtensionConsentError.accessChanged
        }
        guard let index = self.extensions.firstIndex(where: { $0.id == review.id }),
              var pending = self.extensions[index].pendingUpdate
        else { throw ExtensionConsentError.unavailable }
        let previous = self.extensions[index]
        pending.needsReview = false
        pending.approvedPermissions = review.permissions
        self.extensions[index].pendingUpdate = pending
        do {
            try self.persist()
        } catch {
            self.extensions[index] = previous
            throw error
        }
    }

    /// Puts each waiting update in its extension's place. `loaded` are the extensions already
    /// running, which keep their files until the next launch.
    func applyStagedUpdates(skipping loaded: Set<String> = []) {
        var changed = false
        for index in self.extensions.indices {
            let ext = self.extensions[index]
            guard let pending = ext.pendingUpdate, !pending.needsReview, !loaded.contains(ext.id),
                  let base = self.managedExtensionsDirectoryURL,
                  let staged = self.stagedUpdateURL(for: ext)
            else { continue }

            let manifestURL = staged.appendingPathComponent("manifest.json")
            guard let data = try? Data(contentsOf: manifestURL),
                  let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
            else {
                // The download is gone or broken. Forget it; the next check fetches it again.
                try? FileManager.default.removeItem(at: staged)
                self.extensions[index].pendingUpdate = nil
                changed = true
                continue
            }

            let live = base.appendingPathComponent(ext.relativePath, isDirectory: true)
            do {
                if FileManager.default.fileExists(atPath: live.path) {
                    _ = try FileManager.default.replaceItemAt(live, withItemAt: staged)
                } else {
                    try FileManager.default.moveItem(at: staged, to: live)
                }
            } catch {
                self.logger.error("Failed to apply the update of \(ext.name, privacy: .public): \(error.localizedDescription)")
                continue
            }

            var updated = ext
            updated.version = pending.version
            updated.pendingUpdate = nil
            if let approved = pending.approvedPermissions {
                updated.approvedPermissions = approved
            }
            (updated.optionsPath, updated.popupPath) = Self.pagePaths(in: manifest)
            updated.localBookmark = try? live.bookmarkData(
                options: Self.bookmarkCreationOptions,
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
            self.extensions[index] = updated
            changed = true
            self.logger.info("Updated \(ext.name, privacy: .public) to \(pending.version, privacy: .public)")
        }
        if changed {
            self.save()
        }
    }
}

// MARK: - ExtensionDataRemovalQueue

/// IDs of removed extensions whose stored data the next launch clears again,
/// before any extension loads.
enum ExtensionDataRemovalQueue {
    private static let key = "extensions.pendingDataRemoval"

    static var ids: Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: self.key) ?? [])
    }

    static func add(_ id: String) {
        UserDefaults.standard.set(Array(self.ids.union([id])).sorted(), forKey: self.key)
    }

    static func remove(_ cleared: Set<String>) {
        let remaining = self.ids.subtracting(cleared)
        if remaining.isEmpty {
            UserDefaults.standard.removeObject(forKey: self.key)
        } else {
            UserDefaults.standard.set(Array(remaining).sorted(), forKey: self.key)
        }
    }
}
