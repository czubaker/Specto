import Foundation

// MARK: - OwnerOnlyFile

/// Small files that hold secrets, such as the sign-in backup, readable only by
/// the user who owns them (mode 0600).
///
/// Sandboxed builds keep them in their own container, which macOS also keeps
/// other apps from reading without the user's permission.
enum OwnerOnlyFile {
    /// Writes `data` atomically, creating the parent folder when needed.
    static func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        try data.write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    /// Returns nil when there is no file.
    static func read(at url: URL) throws -> Data? {
        do {
            return try Data(contentsOf: url)
        } catch let error as CocoaError where error.code == .fileReadNoSuchFile {
            return nil
        }
    }

    /// Succeeds when there is no file.
    static func remove(at url: URL) throws {
        do {
            try FileManager.default.removeItem(at: url)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }
}
