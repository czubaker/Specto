import AppKit
import Testing
@testable import Specto

// MARK: - QueueListControllerTests

@Suite(.tags(.model))
@MainActor
struct QueueListControllerTests {
    private final class ReloadCountingTableView: DraggableTableView {
        private(set) var reloadCount = 0

        override func reloadData() {
            self.reloadCount += 1
            super.reloadData()
        }
    }

    private static func entry(_ title: String, id: UUID = UUID(), thumbnailURL: URL? = nil) -> QueueEntry {
        QueueEntry(
            id: id,
            song: Song(id: title, title: title, artists: [], album: nil, duration: nil, thumbnailURL: thumbnailURL, videoId: title)
        )
    }

    private static func makeCoordinator(entries: [QueueEntry]) -> QueueListControllerRepresentable.Coordinator {
        QueueListControllerRepresentable.Coordinator(
            entries: entries,
            currentIndex: 0,
            isPlaying: true,
            favoritesManager: FavoritesManager(skipLoad: true),
            likeStatusManager: SongLikeStatusManager(),
            allowsLikeActions: false,
            onSelect: { _ in },
            onReorder: { _, _ in },
            onRemove: { _ in },
            onStartRadio: { _ in }
        )
    }

    @Test("The table reloads only when its rows change")
    func reloadsOnlyForChangedRows() {
        let entries = [Self.entry("one"), Self.entry("two")]
        let coordinator = Self.makeCoordinator(entries: entries)
        let viewController = QueueListControllerRepresentable.QueueListViewController()
        let tableView = ReloadCountingTableView()
        viewController.tableView = tableView
        coordinator.viewController = viewController

        coordinator.show(entries: entries, currentIndex: 1, isPlaying: false)
        #expect(tableView.reloadCount == 0)
        #expect(coordinator.currentIndex == 1)

        coordinator.show(entries: entries.reversed(), currentIndex: 0, isPlaying: false)
        #expect(tableView.reloadCount == 1)

        coordinator.show(entries: [entries[0]], currentIndex: 0, isPlaying: false)
        #expect(tableView.reloadCount == 2)
    }

    @Test("Rows on screen follow the current track, a pause, and a title that arrives later")
    func updatesLoadedRowsInPlace() async throws {
        // Artwork from the disk cache, so the rows ask no server for it.
        let thumbnailURL = try #require(URL(string: "https://example.com/\(UUID().uuidString).png"))
        try await ImageCache.shared.saveToDiskForTesting(url: thumbnailURL, data: Self.artworkData())
        let diskPath = await ImageCache.shared.diskCachePathForTesting(url: thumbnailURL)
        defer { try? FileManager.default.removeItem(at: diskPath) }

        let first = Self.entry("one", thumbnailURL: thumbnailURL)
        let second = Self.entry("two", thumbnailURL: thumbnailURL)
        let coordinator = Self.makeCoordinator(entries: [first, second])
        let viewController = QueueListControllerRepresentable.QueueListViewController()
        viewController.coordinator = coordinator
        coordinator.viewController = viewController
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 400, height: 300),
            styleMask: [.titled],
            backing: .buffered,
            defer: false
        )
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = viewController.view
        window.contentView?.layoutSubtreeIfNeeded()

        let tableView = try #require(viewController.tableView)
        let firstCell = try #require(tableView.view(atColumn: 0, row: 0, makeIfNecessary: false) as? QueueTableCellView)
        let secondCell = try #require(tableView.view(atColumn: 0, row: 1, makeIfNecessary: false) as? QueueTableCellView)
        #expect(Self.descendants(of: EqualizerBarsView.self, in: firstCell).count == 1)
        #expect(Self.descendants(of: EqualizerBarsView.self, in: secondCell).isEmpty)

        coordinator.show(
            entries: [first, Self.entry("renamed", id: second.id, thumbnailURL: thumbnailURL)],
            currentIndex: 1,
            isPlaying: false
        )
        #expect(Self.descendants(of: EqualizerBarsView.self, in: firstCell).isEmpty)
        #expect(Self.descendants(of: NSTextField.self, in: secondCell).contains { $0.stringValue == "renamed" })

        let bars = try #require(Self.descendants(of: EqualizerBarsView.self, in: secondCell).first)
        bars.layoutSubtreeIfNeeded()
        #expect(bars.barLayers.count == 3)
        #expect(bars.barLayers.allSatisfy { $0.animationKeys() == nil })
    }

    @Test("A row's menu offers Remove from Queue for every track but the current one")
    func rowMenu() throws {
        let coordinator = Self.makeCoordinator(entries: [Self.entry("one"), Self.entry("two")])
        let remove = String(localized: "Remove from Queue")

        let currentMenu = try #require(coordinator.menu(forRow: 0))
        #expect(!currentMenu.items.contains { $0.title == remove })
        #expect(currentMenu.items.last?.isSeparatorItem == false)

        let otherMenu = try #require(coordinator.menu(forRow: 1))
        #expect(otherMenu.items.last?.title == remove)
    }

    @Test("A right click opens the menu of the row under the pointer, and none below the last row")
    func menuUnderPointer() throws {
        let coordinator = Self.makeCoordinator(entries: [Self.entry("one"), Self.entry("two")])
        let viewController = QueueListControllerRepresentable.QueueListViewController()
        viewController.coordinator = coordinator
        coordinator.viewController = viewController
        // Outside a window the table makes no cells, which would ask YouTube for artwork.
        viewController.view.setFrameSize(NSSize(width: 400, height: 300))
        let tableView = try #require(viewController.tableView)

        func menu(atY y: CGFloat) throws -> NSMenu? {
            let event = try #require(NSEvent.mouseEvent(
                with: .rightMouseDown,
                location: tableView.convert(NSPoint(x: 100, y: y), to: nil),
                modifierFlags: [],
                timestamp: 0,
                windowNumber: 0,
                context: nil,
                eventNumber: 0,
                clickCount: 1,
                pressure: 1
            ))
            return tableView.menu(for: event)
        }

        let secondRow = tableView.rect(ofRow: 1)
        let rowMenu = try menu(atY: secondRow.midY)
        #expect(rowMenu?.items.last?.title == String(localized: "Remove from Queue"))
        let emptySpaceMenu = try menu(atY: secondRow.maxY + 20)
        #expect(emptySpaceMenu == nil)
    }

    private static func descendants<View: NSView>(of type: View.Type, in view: NSView) -> [View] {
        view.subviews.flatMap { [$0 as? View].compactMap(\.self) + Self.descendants(of: type, in: $0) }
    }

    private static func artworkData() throws -> Data {
        let bitmap = try #require(NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: 4,
            pixelsHigh: 4,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ))
        return try #require(bitmap.representation(using: .png, properties: [:]))
    }
}
