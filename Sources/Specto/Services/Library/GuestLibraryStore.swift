import Foundation

// MARK: - GuestLibraryStore

/// Reads and writes the Guest library files.
///
/// Follows `FavoritesManager`: writes are atomic and debounced, and a file that
/// exists but can't be read leaves its collection read-only, so a damaged or
/// newer-format file is never replaced by an empty one.
@MainActor
final class GuestLibraryStore {
    private let directory: URL?
    private let saveDelay: Duration
    private let writer = GuestLibraryFileWriter()

    private(set) var isLibraryReadOnly = false
    private(set) var isHistoryReadOnly = false

    private var pendingLibrary: GuestLibrarySnapshot?
    private var pendingHistory: GuestHistorySnapshot?
    private var librarySaveTask: Task<Void, Never>?
    private var historySaveTask: Task<Void, Never>?

    /// Keeps everything in memory. `directory == nil` never touches the disk.
    init(directory: URL?, saveDelay: Duration = .milliseconds(500)) {
        self.directory = directory
        self.saveDelay = saveDelay
    }

    /// The app's store, or an in-memory one under tests.
    static var live: GuestLibraryStore {
        if UITestConfig.isRunningUnitTests || UITestConfig.isUITestMode {
            return GuestLibraryStore(directory: nil)
        }
        return GuestLibraryStore(directory: defaultDirectory)
    }

    static var defaultDirectory: URL {
        FavoritesManager.defaultStorageDirectory
            .appendingPathComponent("Profiles", isDirectory: true)
            .appendingPathComponent("guest", isDirectory: true)
            .appendingPathComponent("Library", isDirectory: true)
    }

    var libraryURL: URL? {
        self.directory?.appendingPathComponent("library.json")
    }

    var historyURL: URL? {
        self.directory?.appendingPathComponent("history.json")
    }

    // MARK: - Load

    func loadLibrary() -> GuestLibrarySnapshot? {
        let result: LoadResult<GuestLibrarySnapshot> = Self.load(from: self.libraryURL) { $0.version }
        switch result {
        case let .loaded(snapshot):
            return snapshot
        case .missing:
            return nil
        case .unreadable:
            self.isLibraryReadOnly = true
            return nil
        }
    }

    func loadHistory() -> GuestHistorySnapshot? {
        let result: LoadResult<GuestHistorySnapshot> = Self.load(from: self.historyURL) { $0.version }
        switch result {
        case let .loaded(snapshot):
            return snapshot
        case .missing:
            return nil
        case .unreadable:
            self.isHistoryReadOnly = true
            return nil
        }
    }

    enum LoadResult<Value> {
        case loaded(Value)
        case missing
        case unreadable
    }

    static func load<Value: Decodable>(
        from url: URL?,
        version: (Value) -> Int
    ) -> LoadResult<Value> {
        guard let url else { return .missing }
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            let data = try Data(contentsOf: url)
            let value = try JSONDecoder.guestLibrary.decode(Value.self, from: data)
            guard version(value) <= GuestLibrarySnapshot.currentVersion else {
                DiagnosticsLogger.history.error("Guest library file is from a newer Specto; leaving it untouched")
                return .unreadable
            }
            return .loaded(value)
        } catch {
            DiagnosticsLogger.history.error("Failed to read Guest library file: \(error.localizedDescription)")
            return .unreadable
        }
    }

    // MARK: - Save

    func scheduleLibrarySave(_ snapshot: GuestLibrarySnapshot) {
        guard !self.isLibraryReadOnly else { return }
        self.pendingLibrary = snapshot
        self.librarySaveTask?.cancel()
        self.librarySaveTask = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            self?.writePendingLibrary()
        }
    }

    func scheduleHistorySave(_ snapshot: GuestHistorySnapshot) {
        guard !self.isHistoryReadOnly else { return }
        self.pendingHistory = snapshot
        self.historySaveTask?.cancel()
        self.historySaveTask = Task { [weak self, saveDelay] in
            try? await Task.sleep(for: saveDelay)
            guard !Task.isCancelled else { return }
            self?.writePendingHistory()
        }
    }

    /// Writes whatever is pending right away, on the calling thread.
    func flush() {
        self.librarySaveTask?.cancel()
        self.historySaveTask?.cancel()
        self.writePendingLibrary(synchronously: true)
        self.writePendingHistory(synchronously: true)
    }

    private func writePendingLibrary(synchronously: Bool = false) {
        guard let snapshot = self.pendingLibrary else { return }
        self.pendingLibrary = nil
        guard let url = self.libraryURL else { return }
        self.writer.write(snapshot, to: url, synchronously: synchronously)
    }

    private func writePendingHistory(synchronously: Bool = false) {
        guard let snapshot = self.pendingHistory else { return }
        self.pendingHistory = nil
        guard let url = self.historyURL else { return }
        self.writer.write(snapshot, to: url, synchronously: synchronously)
    }
}

// MARK: - GuestLibraryFileWriter

/// Writes files off the main actor. Each write takes a sequence number under a
/// lock, and a write older than the last one done for its file is dropped, so
/// background writes and a synchronous flush at quit can't land out of order.
final class GuestLibraryFileWriter: @unchecked Sendable {
    private let lock = NSLock()
    private var nextSequence: UInt64 = 0
    private var writtenSequenceByPath: [String: UInt64] = [:]

    func write(_ value: some Encodable & Sendable, to url: URL, synchronously: Bool) {
        let sequence = self.reserveSequence()
        if synchronously {
            self.perform(value, to: url, sequence: sequence)
        } else {
            Task.detached(priority: .utility) {
                self.perform(value, to: url, sequence: sequence)
            }
        }
    }

    private func reserveSequence() -> UInt64 {
        self.lock.lock()
        defer { self.lock.unlock() }
        self.nextSequence &+= 1
        return self.nextSequence
    }

    private func perform(_ value: some Encodable, to url: URL, sequence: UInt64) {
        do {
            let data = try JSONEncoder.guestLibrary.encode(value)
            self.lock.lock()
            defer { self.lock.unlock() }
            guard sequence > self.writtenSequenceByPath[url.path, default: 0] else { return }
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try data.write(to: url, options: .atomic)
            self.writtenSequenceByPath[url.path] = sequence
        } catch {
            DiagnosticsLogger.history.error("Failed to save Guest library file: \(error.localizedDescription)")
        }
    }
}

// MARK: - Coders

extension JSONEncoder {
    static var guestLibrary: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

extension JSONDecoder {
    static var guestLibrary: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
