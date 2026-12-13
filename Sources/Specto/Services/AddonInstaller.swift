import CryptoKit
import Foundation

// MARK: - AddonInstaller

/// Installs addons from their projects' official GitHub releases as managed
/// extensions, and removes them with their data. A download is accepted only
/// from GitHub, at the size and SHA-256 digest the release lists for it.
@MainActor
@Observable
final class AddonInstaller {
    static let shared = AddonInstaller()

    enum Phase: Equatable {
        case downloading
        case installing
    }

    enum InstallError: LocalizedError, Equatable {
        case noBuild
        case unverifiable
        case verificationFailed
        case badArchive
        case noManifest

        var errorDescription: String? {
            switch self {
            case .noBuild:
                String(localized: "The project's latest release has no Safari build to install.")
            case .unverifiable:
                String(localized: "The download can't be verified, so it wasn't installed.")
            case .verificationFailed:
                String(localized: "The download doesn't match the release, so it wasn't installed.")
            case .badArchive:
                String(localized: "The download couldn't be unpacked.")
            case .noManifest:
                String(localized: "The download doesn't contain an extension.")
            }
        }
    }

    /// Addons being downloaded or installed right now.
    private(set) var phases: [Addon: Phase] = [:]

    private let manager: ExtensionsManager
    private let session: URLSession
    private let defaults: UserDefaults
    private let logger = DiagnosticsLogger.extensions
    private var isCheckingForUpdates = false

    /// Releases are a few megabytes; anything far larger isn't the build.
    private static let maximumDownloadSize = 64 * 1024 * 1024

    /// What every download and unpacked build in the temporary folder is named after.
    nonisolated static let temporaryItemPrefix = "specto-addon-"

    /// How old a download in the temporary folder is before it counts as abandoned. A download
    /// and its unpacking take seconds.
    private static let abandonedDownloadAge: TimeInterval = 60 * 60

    /// Whether installed addons follow their projects' releases by themselves. On unless
    /// the user turned it off; settings bind to this key.
    static let automaticUpdatesKey = "addons.updatesAutomatically"
    static let lastUpdateCheckKey = "addons.lastUpdateCheck"
    static let lastUpdateAttemptKey = "addons.lastUpdateAttempt"

    /// How often the projects are asked for a new release.
    static let updateCheckInterval: TimeInterval = 24 * 60 * 60
    /// How soon a check that failed is tried again.
    static let updateRetryInterval: TimeInterval = 60 * 60

    init(manager: ExtensionsManager = .shared, session: URLSession = .shared, defaults: UserDefaults = .standard) {
        self.manager = manager
        self.session = session
        self.defaults = defaults
    }

    func installedExtension(for addon: Addon) -> ManagedExtension? {
        self.manager.extensions.first { $0.addon == addon }
    }

    /// Downloads and installs the latest release of `addon`, replacing an
    /// older install, and returns the managed extension's ID for its
    /// permission review.
    func install(_ addon: Addon) async throws -> String {
        guard self.phases[addon] == nil else { throw CancellationError() }
        self.phases[addon] = .downloading
        defer { self.phases[addon] = nil }

        let release = try await self.latestRelease(of: addon)
        let build = try await self.verifiedBuild(of: addon, in: release, phaseOnceDownloaded: .installing)
        defer { try? FileManager.default.removeItem(at: build.unpacked) }

        if let existing = self.installedExtension(for: addon) {
            await self.manager.removeExtensionAndData(id: existing.id)
        }
        let id = try self.manager.addExtension(at: build.folder, addon: addon, version: release.tagName)
        self.logger.info("Installed addon \(addon.rawValue, privacy: .public) \(release.tagName, privacy: .public)")
        return id
    }

    /// Downloads a release's Safari build, accepts it only at the size and digest the
    /// release lists, and unpacks it. The caller deletes `unpacked` when done with `folder`.
    private func verifiedBuild(
        of addon: Addon,
        in release: GitHubRelease,
        phaseOnceDownloaded: Phase? = nil
    ) async throws -> (unpacked: URL, folder: URL) {
        guard let asset = release.assets.first(where: { addon.isBuild(named: $0.name) }) else {
            throw InstallError.noBuild
        }
        guard let digest = asset.sha256, asset.size > 0, asset.size <= Self.maximumDownloadSize else {
            throw InstallError.unverifiable
        }
        let archive = try await self.download(asset)
        defer { try? FileManager.default.removeItem(at: archive) }
        guard try Self.sha256(of: archive) == digest else {
            throw InstallError.verificationFailed
        }

        if let phaseOnceDownloaded {
            self.phases[addon] = phaseOnceDownloaded
        }
        let unpacked = try await Self.unpack(archive)
        do {
            return try (unpacked, Self.extensionFolder(in: unpacked))
        } catch {
            try? FileManager.default.removeItem(at: unpacked)
            throw error
        }
    }

    /// Removes `addon`'s files and the data it stored.
    func remove(_ addon: Addon) async {
        guard let installed = self.installedExtension(for: addon) else { return }
        await self.manager.removeExtensionAndData(id: installed.id)
        self.logger.info("Removed addon \(addon.rawValue, privacy: .public)")
    }

    // MARK: Updates

    /// What the app calls when it launches and when it comes back to the front.
    static func checkForUpdatesInBackground() {
        guard !UITestConfig.isUITestMode, !UITestConfig.isRunningUnitTests else { return }
        // Not a lower priority: the system throttles the disk for those, and unpacking a
        // thousand small files then takes minutes, long enough for the app to be put away
        // in the middle of it.
        Task(priority: .medium) {
            await AddonInstaller.shared.checkForUpdatesIfDue()
        }
    }

    /// Asks for updates when the last check is a day old, or an hour old if it failed.
    /// Cheap to call at every launch and every return to the app.
    func checkForUpdatesIfDue(now: Date = Date()) async {
        guard self.defaults.object(forKey: Self.automaticUpdatesKey) as? Bool ?? true,
              !self.isCheckingForUpdates,
              self.manager.extensions.contains(where: { $0.addon != nil })
        else { return }
        if let last = self.defaults.object(forKey: Self.lastUpdateCheckKey) as? Date,
           now.timeIntervalSince(last) < Self.updateCheckInterval
        {
            return
        }
        if let lastAttempt = self.defaults.object(forKey: Self.lastUpdateAttemptKey) as? Date,
           now.timeIntervalSince(lastAttempt) < Self.updateRetryInterval
        {
            return
        }
        self.defaults.set(now, forKey: Self.lastUpdateAttemptKey)
        if await self.checkForUpdates() {
            self.defaults.set(now, forKey: Self.lastUpdateCheckKey)
        }
    }

    /// Downloads the latest release of every installed addon that isn't on it yet and
    /// leaves it waiting for the next launch (`ExtensionsManager.stageUpdate`). Returns
    /// false when a project couldn't be asked or its release couldn't be taken.
    @discardableResult
    func checkForUpdates() async -> Bool {
        guard !self.isCheckingForUpdates else { return false }
        self.isCheckingForUpdates = true
        defer { self.isCheckingForUpdates = false }
        self.removeAbandonedDownloads()

        var reachedAll = true
        for addon in Addon.allCases {
            guard let installed = self.installedExtension(for: addon), self.phases[addon] == nil else { continue }
            do {
                try await self.stageUpdate(of: addon, installed: installed)
            } catch {
                reachedAll = false
                self.logger.error("Failed to update addon \(addon.rawValue, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return reachedAll
    }

    /// A download or an unpacked build left in the temporary folder by a check the app
    /// didn't live to finish. Nothing of this installer's is in flight when this runs. A young
    /// one may still be another copy of the app's: outside the sandbox (a test run, a build
    /// started from the command line) every copy has the same temporary folder. It is left
    /// for a later check.
    private func removeAbandonedDownloads() {
        guard self.phases.isEmpty else { return }
        let temporary = FileManager.default.temporaryDirectory
        let cutoff = Date().addingTimeInterval(-Self.abandonedDownloadAge)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: temporary.path)) ?? []
        for name in names where name.hasPrefix(Self.temporaryItemPrefix) {
            let item = temporary.appendingPathComponent(name)
            let modified = (try? item.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let modified, modified < cutoff else { continue }
            try? FileManager.default.removeItem(at: item)
        }
    }

    private func stageUpdate(of addon: Addon, installed: ManagedExtension) async throws {
        let release = try await self.latestRelease(of: addon)
        guard release.tagName != installed.version, release.tagName != installed.pendingUpdate?.version else { return }

        // Held like an install, so the addon isn't removed or installed over meanwhile.
        self.phases[addon] = .downloading
        defer { self.phases[addon] = nil }
        let build = try await self.verifiedBuild(of: addon, in: release)
        defer { try? FileManager.default.removeItem(at: build.unpacked) }
        try await self.manager.stageUpdate(id: installed.id, from: build.folder, version: release.tagName)
    }

    // MARK: Release

    private func latestRelease(of addon: Addon) async throws -> GitHubRelease {
        guard let url = URL(string: "https://api.github.com/repos/\(addon.repository)/releases/latest") else {
            throw URLError(.badURL)
        }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("2022-11-28", forHTTPHeaderField: "X-GitHub-Api-Version")
        let (data, response) = try await self.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try JSONDecoder().decode(GitHubRelease.self, from: data)
    }

    private func download(_ asset: GitHubRelease.Asset) async throws -> URL {
        guard Self.isGitHubHost(asset.downloadURL) else { throw InstallError.unverifiable }
        let (temporary, response) = try await self.session.download(from: asset.downloadURL)
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Self.temporaryItemPrefix)\(UUID().uuidString).zip")
        try FileManager.default.moveItem(at: temporary, to: destination)
        guard let http = response as? HTTPURLResponse, http.statusCode == 200,
              let finalURL = http.url, Self.isGitHubHost(finalURL)
        else {
            try? FileManager.default.removeItem(at: destination)
            throw InstallError.unverifiable
        }
        let size = (try? destination.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
        guard size == asset.size else {
            try? FileManager.default.removeItem(at: destination)
            throw InstallError.verificationFailed
        }
        return destination
    }

    nonisolated static func isGitHubHost(_ url: URL) -> Bool {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return false }
        return host == "github.com" || host.hasSuffix(".githubusercontent.com")
    }

    nonisolated static func sha256(of file: URL) throws -> String {
        let data = try Data(contentsOf: file, options: .mappedIfSafe)
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Unpacking

    /// Unpacks a zip into a new temporary folder. `AddonArchive` writes only
    /// the entries it checked (plain files and folders inside the folder),
    /// and the folder is checked again after.
    nonisolated static func unpack(_ archive: URL) async throws -> URL {
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(Self.temporaryItemPrefix)\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        do {
            try AddonArchive.extract(archive, to: destination)
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw InstallError.badArchive
        }
        guard Self.containsOnlyPlainItems(destination) else {
            try? FileManager.default.removeItem(at: destination)
            throw InstallError.badArchive
        }
        return destination
    }

    nonisolated static func containsOnlyPlainItems(_ folder: URL) -> Bool {
        let root = Self.resolvedPath(of: folder)
        guard let enumerator = FileManager.default.enumerator(
            at: folder,
            includingPropertiesForKeys: [.isSymbolicLinkKey],
            options: []
        ) else { return false }
        for case let item as URL in enumerator {
            if (try? item.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true {
                return false
            }
            guard Self.resolvedPath(of: item).hasPrefix(root + "/") else { return false }
        }
        return true
    }

    /// Where a file really is, written one way. /var is a link to /private/var, and Foundation
    /// leaves the /private on some paths and takes it off others, so it comes off here always:
    /// an iPhone's temporary folder is under it.
    nonisolated static func resolvedPath(of url: URL) -> String {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path.hasPrefix("/private/") ? String(path.dropFirst("/private".count)) : path
    }

    /// The folder with the extension's `manifest.json`: the archive's root,
    /// or the one folder it holds.
    nonisolated static func extensionFolder(in unpacked: URL) throws -> URL {
        let fileManager = FileManager.default
        var candidates = [unpacked]
        var depth = 0
        while depth < 3, !candidates.isEmpty {
            if let match = candidates.first(where: {
                fileManager.fileExists(atPath: $0.appendingPathComponent("manifest.json").path)
            }) {
                return match
            }
            candidates = candidates.flatMap { folder in
                ((try? fileManager.contentsOfDirectory(
                    at: folder,
                    includingPropertiesForKeys: [.isDirectoryKey],
                    options: [.skipsHiddenFiles]
                )) ?? []).filter {
                    $0.lastPathComponent != "__MACOSX"
                        && (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
                }
            }
            depth += 1
        }
        throw InstallError.noManifest
    }
}

// MARK: - GitHubRelease

/// The parts of GitHub's release API response an install needs.
struct GitHubRelease: Decodable {
    struct Asset: Decodable {
        let name: String
        let downloadURL: URL
        let size: Int
        /// "sha256:<hex>", which GitHub computes when the asset is uploaded.
        let digest: String?

        var sha256: String? {
            guard let digest, digest.hasPrefix("sha256:") else { return nil }
            let hex = digest.dropFirst("sha256:".count).lowercased()
            return hex.count == 64 && hex.allSatisfy(\.isHexDigit) ? hex : nil
        }

        private enum CodingKeys: String, CodingKey {
            case name
            case downloadURL = "browser_download_url"
            case size
            case digest
        }
    }

    let tagName: String
    let assets: [Asset]

    private enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case assets
    }
}
