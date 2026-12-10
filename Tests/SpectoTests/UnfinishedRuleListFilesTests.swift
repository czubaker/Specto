import Foundation
import Testing
@testable import Specto

// MARK: - UnfinishedRuleListFilesTests

@Suite(.tags(.service))
struct UnfinishedRuleListFilesTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func makeTemporaryDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("UnfinishedRuleListFilesTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    /// Writes a file of `size` bytes that was last written to `age` seconds before `now`.
    @discardableResult
    private func makeFile(_ name: String, in directory: URL, size: Int = 16, age: TimeInterval) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(name)
        try Data(count: size).write(to: file)
        try FileManager.default.setAttributes(
            [.modificationDate: self.now.addingTimeInterval(-age)],
            ofItemAtPath: file.path
        )
        return file
    }

    private func exists(_ url: URL) -> Bool {
        FileManager.default.fileExists(atPath: url.path)
    }

    @Test("Only the name WebKit gives a rule list it is building counts as one", arguments: [
        ("ContentRuleListhvXTUE", true),
        ("ContentRuleList984u2d", true),
        ("ContentRuleList", false),
        ("ContentRuleLists", false),
        ("ContentRuleListhvXTU", false),
        ("ContentRuleListhvXTUEx", false),
        ("ContentRuleList.plist", false),
        ("ContentRuleListhv-TUE", false),
        ("DeclarativeNetRequestContentRuleList.data", false),
        ("State.plist", false),
    ])
    func recognisesTemporaryNames(name: String, expected: Bool) {
        #expect(UnfinishedRuleListFiles.isTemporaryName(name) == expected)
    }

    @Test("An iPhone's extension storage is under the app's identifier, a sandboxed Mac's also beside it")
    func findsStorageRoots() {
        let library = URL(fileURLWithPath: "/Library", isDirectory: true)

        let unsandboxed = UnfinishedRuleListFiles.storageRoots(
            library: library, bundleIdentifier: "com.example.app", isSandboxed: false
        )
        #expect(unsandboxed.map(\.path) == ["/Library/WebKit/com.example.app/WebExtensions"])

        let sandboxed = UnfinishedRuleListFiles.storageRoots(
            library: library, bundleIdentifier: "com.example.app", isSandboxed: true
        )
        #expect(sandboxed.map(\.path) == [
            "/Library/WebKit/com.example.app/WebExtensions",
            "/Library/WebKit/WebExtensions",
        ])

        let nameless = UnfinishedRuleListFiles.storageRoots(library: library, bundleIdentifier: nil, isSandboxed: false)
        #expect(nameless.isEmpty)
    }

    @Test("Unfinished rule lists left for an hour go; everything else stays")
    func removesOnlyStaleUnfinishedFiles() throws {
        let root = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let extensionDirectory = root
            .appendingPathComponent("Default", isDirectory: true)
            .appendingPathComponent("A90FC309-1C13-4413-9161-7238FE888235", isDirectory: true)

        let stale = try self.makeFile("ContentRuleListhvXTUE", in: extensionDirectory, size: 300, age: 2 * 60 * 60)
        let staleToo = try self.makeFile("ContentRuleList984u2d", in: extensionDirectory, size: 200, age: 3 * 24 * 60 * 60)
        let beingBuilt = try self.makeFile("ContentRuleListP6XJw6", in: extensionDirectory, age: 30)
        let finished = try self.makeFile(
            "DeclarativeNetRequestContentRuleList.data", in: extensionDirectory, age: 5 * 24 * 60 * 60
        )
        let state = try self.makeFile("State.plist", in: extensionDirectory, age: 5 * 24 * 60 * 60)
        // Not an extension's directory: one level short, and one too deep.
        let shallow = try self.makeFile("ContentRuleListAAAAAA", in: root.appendingPathComponent("Default"), age: 2 * 60 * 60)
        let deep = try self.makeFile(
            "ContentRuleListBBBBBB", in: extensionDirectory.appendingPathComponent("Nested"), age: 2 * 60 * 60
        )
        // A directory that happens to carry the name.
        let namesake = extensionDirectory.appendingPathComponent("ContentRuleListCCCCCC", isDirectory: true)
        try FileManager.default.createDirectory(at: namesake, withIntermediateDirectories: true)

        let removal = UnfinishedRuleListFiles.remove(
            in: [root, root.appendingPathComponent("Missing")],
            untouchedSince: self.now.addingTimeInterval(-UnfinishedRuleListFiles.minimumAge)
        )

        #expect(removal == UnfinishedRuleListFiles.Removal(files: 2, bytes: 500))
        #expect(!self.exists(stale))
        #expect(!self.exists(staleToo))
        #expect(self.exists(beingBuilt))
        #expect(self.exists(finished))
        #expect(self.exists(state))
        #expect(self.exists(shallow))
        #expect(self.exists(deep))
        #expect(self.exists(namesake))
    }

    @Test("Nothing to remove is not an error")
    func leavesAnEmptyStoreAlone() throws {
        let root = try self.makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }

        let removal = UnfinishedRuleListFiles.remove(in: [root], untouchedSince: self.now)

        #expect(removal == UnfinishedRuleListFiles.Removal())
    }
}
