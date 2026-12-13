import Foundation
import Testing
@testable import Specto

// MARK: - Addon updates

/// Part of `AddonInstallerTests` so these run in its serial order: they share its stubbed network.
extension AddonInstallerTests {
    private static let latestReleaseURL = "https://api.github.com/repos/ajayyy/SponsorBlock/releases/latest"

    /// One test's folder, with an extensions manager in it and an installer on the stubbed network.
    @MainActor
    private struct Fixture {
        let directory: URL
        let manager: ExtensionsManager
        let installer: AddonInstaller
        let defaults: UserDefaults
        let defaultsSuite: String

        var persistenceURL: URL {
            self.directory.appendingPathComponent("extensions.json")
        }

        var extensionsFolder: URL {
            self.directory.appendingPathComponent("ManagedExtensions", isDirectory: true)
        }

        var installed: ManagedExtension? {
            self.installer.installedExtension(for: .sponsorBlock)
        }

        func hasFile(_ name: String, in folder: URL) -> Bool {
            FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
        }

        func cleanUp() {
            try? FileManager.default.removeItem(at: self.directory)
            self.defaults.removePersistentDomain(forName: self.defaultsSuite)
        }
    }

    private static func makeFixture() throws -> Fixture {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("AddonUpdateTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let suite = "AddonUpdateTests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let manager = ExtensionsManager(persistenceURL: directory.appendingPathComponent("extensions.json"))
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AddonStubProtocol.self]
        let installer = AddonInstaller(manager: manager, session: URLSession(configuration: configuration), defaults: defaults)
        return Fixture(directory: directory, manager: manager, installer: installer, defaults: defaults, defaultsSuite: suite)
    }

    /// Makes `tag` the project's latest release: a zip of an extension whose manifest carries
    /// `extra`, with a file named after the tag in it.
    private static func publish(_ tag: String, extra: [String: Any] = [:], in directory: URL) throws {
        let source = directory
            .appendingPathComponent("release-\(tag)", isDirectory: true)
            .appendingPathComponent("SponsorBlock", isDirectory: true)
        try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
        let manifest: [String: Any] = [
            "name": "SponsorBlock",
            "description": "Test extension",
            "manifest_version": 3,
            "version": tag,
        ].merging(extra) { _, new in new }
        try JSONSerialization.data(withJSONObject: manifest).write(to: source.appendingPathComponent("manifest.json"))
        try Data(tag.utf8).write(to: source.appendingPathComponent("\(tag).txt"))

        let archive = directory.appendingPathComponent("SafariExtension-\(tag).zip")
        let ditto = Process()
        ditto.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        ditto.arguments = ["-c", "-k", "--keepParent", source.path, archive.path]
        try ditto.run()
        ditto.waitUntilExit()

        let body = try Data(contentsOf: archive)
        let digest = try AddonInstaller.sha256(of: archive)
        let assetURL = "https://github.com/ajayyy/SponsorBlock/releases/download/\(tag)/SafariExtension.zip"
        let release = """
        {"tag_name": "\(tag)", "assets": [{"name": "SafariExtension.zip", "browser_download_url": "\(assetURL)",
         "size": \(body.count), "digest": "sha256:\(digest)"}]}
        """
        AddonStubProtocol.stubs = [
            self.latestReleaseURL: AddonStub(status: 200, body: Data(release.utf8)),
            assetURL: AddonStub(status: 200, body: body),
        ]
    }

    /// Installs release 1.0 and approves its access, as a user would have.
    private static func installAndApprove(_ fixture: Fixture) async throws -> String {
        try self.publish("1.0", in: fixture.directory)
        let id = try await fixture.installer.install(.sponsorBlock)
        try await fixture.manager.approveExtension(fixture.manager.permissionReview(id: id))
        return id
    }

    @Test("An installed addon takes its project's newer release at the next launch")
    func updateWaitsForTheNextLaunch() async throws {
        let fixture = try Self.makeFixture()
        defer { fixture.cleanUp() }
        let id = try await Self.installAndApprove(fixture)

        // On the latest release already: nothing to wait for.
        #expect(await fixture.installer.checkForUpdates())
        #expect(fixture.installed?.pendingUpdate == nil)

        try Self.publish("2.0", in: fixture.directory)
        #expect(await fixture.installer.checkForUpdates())
        var installed = try #require(fixture.installed)
        let live = fixture.extensionsFolder.appendingPathComponent(installed.relativePath, isDirectory: true)
        let staged = fixture.extensionsFolder.appendingPathComponent("\(installed.relativePath).update", isDirectory: true)
        #expect(installed.version == "1.0")
        #expect(installed.pendingUpdate == ManagedExtension.PendingUpdate(version: "2.0", needsReview: false))
        #expect(fixture.hasFile("1.0.txt", in: live))
        #expect(fixture.hasFile("2.0.txt", in: staged))

        // Asking again downloads nothing new, and a running extension keeps its files.
        #expect(await fixture.installer.checkForUpdates())
        fixture.manager.applyStagedUpdates(skipping: [id])
        #expect(fixture.installed?.version == "1.0")
        #expect(fixture.hasFile("1.0.txt", in: live))

        fixture.manager.applyStagedUpdates()
        installed = try #require(fixture.installed)
        #expect(installed.id == id)
        #expect(installed.version == "2.0")
        #expect(installed.pendingUpdate == nil)
        #expect(installed.isEnabled)
        #expect(fixture.hasFile("2.0.txt", in: live))
        #expect(!fixture.hasFile("1.0.txt", in: live))
        #expect(!FileManager.default.fileExists(atPath: staged.path))

        // The approval still covers what is installed, and the list on disk says so too.
        let review = try await fixture.manager.permissionReview(id: id)
        #expect(fixture.manager.allowsLoading(review.permissions, id: id))
        let reloaded = ExtensionsManager(persistenceURL: fixture.persistenceURL)
        #expect(reloaded.extensions.first?.version == "2.0")
        #expect(reloaded.extensions.first?.isEnabled == true)
    }

    @Test("An update that asks for other access waits for a review of its own")
    func updateWithOtherAccessWaitsForReview() async throws {
        let fixture = try Self.makeFixture()
        defer { fixture.cleanUp() }
        let id = try await Self.installAndApprove(fixture)
        let approvedBefore = try #require(fixture.installed?.approvedPermissions)

        try Self.publish("2.0", extra: ["permissions": ["storage"]], in: fixture.directory)
        #expect(await fixture.installer.checkForUpdates())
        #expect(fixture.installed?.pendingUpdate == ManagedExtension.PendingUpdate(version: "2.0", needsReview: true))

        // The launch leaves the reviewed version in place and running.
        fixture.manager.applyStagedUpdates()
        #expect(fixture.installed?.version == "1.0")
        #expect(fixture.installed?.isEnabled == true)
        #expect(fixture.installed?.approvedPermissions == approvedBefore)

        let review = try await fixture.manager.stagedUpdateReview(id: id)
        #expect(review.isUpdate)
        #expect(review.permissions.permissions == ["storage"])
        try await fixture.manager.approveStagedUpdate(review)
        #expect(fixture.installed?.version == "1.0")
        #expect(fixture.installed?.pendingUpdate?.needsReview == false)

        fixture.manager.applyStagedUpdates()
        let installed = try #require(fixture.installed)
        #expect(installed.version == "2.0")
        #expect(installed.pendingUpdate == nil)
        #expect(installed.isEnabled)
        #expect(installed.approvedPermissions == review.permissions)
        #expect(fixture.manager.allowsLoading(review.permissions, id: id))
    }

    @Test("Projects are asked once a day, an hour after a try that failed, and never with updates off")
    func checksAreSpacedOut() async throws {
        let fixture = try Self.makeFixture()
        defer { fixture.cleanUp() }
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        func lastAttempt() -> Date? {
            fixture.defaults.object(forKey: AddonInstaller.lastUpdateAttemptKey) as? Date
        }
        func lastCheck() -> Date? {
            fixture.defaults.object(forKey: AddonInstaller.lastUpdateCheckKey) as? Date
        }

        // No addon installed: nobody is asked.
        await fixture.installer.checkForUpdatesIfDue(now: start)
        #expect(lastAttempt() == nil)

        _ = try await Self.installAndApprove(fixture)
        fixture.defaults.set(false, forKey: AddonInstaller.automaticUpdatesKey)
        await fixture.installer.checkForUpdatesIfDue(now: start)
        #expect(lastAttempt() == nil)

        fixture.defaults.set(true, forKey: AddonInstaller.automaticUpdatesKey)
        await fixture.installer.checkForUpdatesIfDue(now: start)
        #expect(lastAttempt() == start)
        #expect(lastCheck() == start)

        await fixture.installer.checkForUpdatesIfDue(now: start.addingTimeInterval(23 * 3600))
        #expect(lastAttempt() == start)

        // The next day GitHub doesn't answer: tried, not counted, and not tried again at once.
        AddonStubProtocol.stubs = [Self.latestReleaseURL: AddonStub(status: 500, body: Data())]
        let nextDay = start.addingTimeInterval(25 * 3600)
        await fixture.installer.checkForUpdatesIfDue(now: nextDay)
        #expect(lastAttempt() == nextDay)
        #expect(lastCheck() == start)
        await fixture.installer.checkForUpdatesIfDue(now: nextDay.addingTimeInterval(1800))
        #expect(lastAttempt() == nextDay)

        try Self.publish("2.0", in: fixture.directory)
        let anHourLater = nextDay.addingTimeInterval(3660)
        await fixture.installer.checkForUpdatesIfDue(now: anHourLater)
        #expect(lastCheck() == anHourLater)
        #expect(fixture.installed?.pendingUpdate?.version == "2.0")
    }

    @Test("A waiting update goes with its addon, and one whose files are gone is forgotten")
    func waitingUpdatesDoNotOutliveTheirFiles() async throws {
        let fixture = try Self.makeFixture()
        defer { fixture.cleanUp() }
        let id = try await Self.installAndApprove(fixture)
        try Self.publish("2.0", in: fixture.directory)
        #expect(await fixture.installer.checkForUpdates())
        let relativePath = try #require(fixture.installed?.relativePath)
        let staged = fixture.extensionsFolder.appendingPathComponent("\(relativePath).update", isDirectory: true)
        #expect(FileManager.default.fileExists(atPath: staged.path))

        try FileManager.default.removeItem(at: staged.appendingPathComponent("manifest.json"))
        fixture.manager.applyStagedUpdates()
        #expect(fixture.installed?.version == "1.0")
        #expect(fixture.installed?.pendingUpdate == nil)
        #expect(!FileManager.default.fileExists(atPath: staged.path))

        // The next check downloads it again; removing the addon takes the download with it.
        #expect(await fixture.installer.checkForUpdates())
        #expect(FileManager.default.fileExists(atPath: staged.path))
        fixture.manager.removeExtension(id: id)
        #expect(!FileManager.default.fileExists(atPath: staged.path))
        #expect(!FileManager.default.fileExists(atPath: fixture.extensionsFolder.path))
    }
}
