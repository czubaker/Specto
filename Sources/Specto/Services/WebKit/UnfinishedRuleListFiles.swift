import Foundation

/// Removes the blocking rule files WebKit began for an extension and never finished.
///
/// WebKit builds an extension's `declarativeNetRequest` rules into one file per extension,
/// `DeclarativeNetRequestContentRuleList.data`. It writes the new file beside the old one
/// under a temporary name, `ContentRuleList` and six random characters, and gives it the real
/// name when it is done. An app that is closed meanwhile leaves the unfinished file where it
/// is, and nothing ever removes it. For uBlock Origin Lite that is up to 117 MB a time: a test
/// simulator that was restarted often held fifty of them, 3.3 GB of the app's storage.
enum UnfinishedRuleListFiles {
    /// What was removed.
    struct Removal: Equatable {
        var files = 0
        var bytes: Int64 = 0
    }

    /// How long a file must have lain untouched to count as left behind. WebKit writes to the
    /// file it is building every few seconds, a couple of minutes apart on a struggling Mac;
    /// a second copy of the app may be building one right now.
    static let minimumAge: TimeInterval = 60 * 60

    private static let temporaryNamePrefix = "ContentRuleList"
    private static let temporaryNameSuffixLength = 6

    /// Whether WebKit gave a file this name for the time it builds a rule list.
    static func isTemporaryName(_ name: String) -> Bool {
        guard name.hasPrefix(self.temporaryNamePrefix) else { return false }
        let suffix = name.dropFirst(Self.temporaryNamePrefix.count)
        return suffix.count == Self.temporaryNameSuffixLength
            && suffix.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
    }

    /// Where WebKit keeps extensions' data under an app's Library directory.
    ///
    /// An iPhone app's, and an unsandboxed Mac app's, is under the app's bundle identifier. A
    /// sandboxed Mac app's Library is its own already, and WebKit leaves the identifier out.
    static func storageRoots(library: URL, bundleIdentifier: String?, isSandboxed: Bool) -> [URL] {
        let webKit = library.appendingPathComponent("WebKit", isDirectory: true)
        var roots: [URL] = []
        if let bundleIdentifier, !bundleIdentifier.isEmpty {
            roots.append(
                webKit
                    .appendingPathComponent(bundleIdentifier, isDirectory: true)
                    .appendingPathComponent("WebExtensions", isDirectory: true)
            )
        }
        if isSandboxed {
            roots.append(webKit.appendingPathComponent("WebExtensions", isDirectory: true))
        }
        return roots
    }

    /// Clears out what a launch that was cut short left behind, as the app starts.
    ///
    /// Off the main thread, and beside the loading of the extensions rather than before it:
    /// what it removes has lain untouched for an hour, so nothing loading now is using it.
    static func removeAtLaunch() {
        guard !UITestConfig.isRunningUnitTests else { return }
        Task.detached(priority: .utility) {
            let removal = Self.removeFromAppLibrary()
            guard removal.files > 0 else { return }
            let megabytes = removal.bytes / 1_048_576
            DiagnosticsLogger.extensions.info("Removed \(removal.files) unfinished rule list file(s), \(megabytes) MB")
        }
    }

    /// Removes the unfinished files this app's extensions left behind.
    @discardableResult
    static func removeFromAppLibrary(now: Date = Date()) -> Removal {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else {
            return Removal()
        }
        #if os(macOS)
            let isSandboxed = ProcessInfo.processInfo.environment["APP_SANDBOX_CONTAINER_ID"] != nil
        #else
            let isSandboxed = true
        #endif
        let roots = Self.storageRoots(
            library: library,
            bundleIdentifier: Bundle.main.bundleIdentifier,
            isSandboxed: isSandboxed
        )
        return Self.remove(in: roots, untouchedSince: now.addingTimeInterval(-Self.minimumAge))
    }

    /// Removes the unfinished files under `roots` that nothing has written to since `cutoff`.
    ///
    /// A root holds one directory per extension store, and a store one per extension.
    @discardableResult
    static func remove(in roots: [URL], untouchedSince cutoff: Date, fileManager: FileManager = .default) -> Removal {
        var removal = Removal()
        for root in roots {
            for store in Self.directories(in: root, fileManager: fileManager) {
                for extensionDirectory in Self.directories(in: store, fileManager: fileManager) {
                    Self.remove(in: extensionDirectory, untouchedSince: cutoff, fileManager: fileManager, into: &removal)
                }
            }
        }
        return removal
    }

    private static func remove(
        in directory: URL,
        untouchedSince cutoff: Date,
        fileManager: FileManager,
        into removal: inout Removal
    ) {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        let files = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys))) ?? []
        for file in files where Self.isTemporaryName(file.lastPathComponent) {
            guard let values = try? file.resourceValues(forKeys: keys),
                  values.isRegularFile == true,
                  let modified = values.contentModificationDate,
                  modified < cutoff
            else { continue }
            do {
                try fileManager.removeItem(at: file)
                removal.files += 1
                removal.bytes += Int64(values.fileSize ?? 0)
            } catch {
                DiagnosticsLogger.extensions.error("Could not remove an unfinished rule list: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    private static func directories(in directory: URL, fileManager: FileManager) -> [URL] {
        let contents = (try? fileManager.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return contents.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }
}
