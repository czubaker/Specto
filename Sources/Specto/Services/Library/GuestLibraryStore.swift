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
    private let writer: GuestLibraryFileWriter

    private(set) var isLibraryReadOnly = false
    private(set) var isHistoryReadOnly = false

    private var pendingLibrary: GuestLibrarySnapshot?
    private var pendingHistory: GuestHistorySnapshot?
    /// The last snapshot handed to a background write, until it lands, so a
    /// quit that interrupts the write can still save it.
    private var backgroundLibraryWrite: BackgroundWrite<GuestLibrarySnapshot>?
    private var backgroundHistoryWrite: BackgroundWrite<GuestHistorySnapshot>?
    private var librarySaveTask: Task<Void, Never>?
    private var historySaveTask: Task<Void, Never>?

    private struct BackgroundWrite<Value> {
        let value: Value
        let sequence: UInt64
    }

    /// Keeps everything in memory. `directory == nil` never touches the disk.
    init(
        directory: URL?,
        saveDelay: Duration = .milliseconds(500),
        writer: GuestLibraryFileWriter = GuestLibraryFileWriter()
    ) {
        self.directory = directory
        self.saveDelay = saveDelay
        self.writer = writer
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
            // Only versions this Specto knows how to read are writable; a newer
            // or unknown one is left as it is.
            guard (1 ... GuestLibrarySnapshot.currentVersion).contains(version(value)) else {
                DiagnosticsLogger.history.error("Guest library file has an unsupported version; leaving it untouched")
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

    /// Writes whatever is pending, or still being written in the background,
    /// right away on the calling thread. Called when the app quits.
    func flush() {
        self.librarySaveTask?.cancel()
        self.historySaveTask?.cancel()
        self.writePendingLibrary(synchronously: true)
        self.writePendingHistory(synchronously: true)
    }

    private func writePendingLibrary(synchronously: Bool = false) {
        self.writePending(
            &self.pendingLibrary,
            backgroundWrite: &self.backgroundLibraryWrite,
            to: self.libraryURL,
            synchronously: synchronously
        )
    }

    private func writePendingHistory(synchronously: Bool = false) {
        self.writePending(
            &self.pendingHistory,
            backgroundWrite: &self.backgroundHistoryWrite,
            to: self.historyURL,
            synchronously: synchronously
        )
    }

    private func writePending<Value: Encodable & Sendable>(
        _ pending: inout Value?,
        backgroundWrite: inout BackgroundWrite<Value>?,
        to url: URL?,
        synchronously: Bool
    ) {
        let snapshot = pending
        pending = nil
        guard let url else { return }
        if let snapshot {
            let sequence = self.writer.write(snapshot, to: url, synchronously: synchronously)
            backgroundWrite = synchronously ? nil : BackgroundWrite(value: snapshot, sequence: sequence)
        } else if synchronously, let unfinished = backgroundWrite {
            // A background write that hasn't landed would die with the app;
            // write it again here. The late copy is then dropped as older.
            backgroundWrite = nil
            if !self.writer.hasWritten(unfinished.sequence, to: url) {
                self.writer.write(unfinished.value, to: url, synchronously: true)
            }
        }
    }
}

// MARK: - GuestLibraryFileWriter

/// Writes files off the main actor. Each write takes a sequence number under a
/// lock, and a write older than the last one done for its file is dropped, so
/// background writes and a synchronous flush at quit can't land out of order.
final class GuestLibraryFileWriter: @unchecked Sendable {
    typealias BackgroundRunner = @Sendable (@escaping @Sendable () -> Void) -> Void

    private let lock = NSLock()
    private let runInBackground: BackgroundRunner
    private var nextSequence: UInt64 = 0
    private var writtenSequenceByPath: [String: UInt64] = [:]

    /// `runInBackground` is replaceable so tests can hold a write back.
    init(runInBackground: @escaping BackgroundRunner = { work in Task.detached(priority: .utility) { work() } }) {
        self.runInBackground = runInBackground
    }

    /// Returns the write's sequence number.
    @discardableResult
    func write(_ value: some Encodable & Sendable, to url: URL, synchronously: Bool) -> UInt64 {
        let sequence = self.reserveSequence()
        if synchronously {
            self.perform(value, to: url, sequence: sequence)
        } else {
            self.runInBackground {
                self.perform(value, to: url, sequence: sequence)
            }
        }
        return sequence
    }

    /// Whether a write with this sequence number, or a newer one, reached the file.
    func hasWritten(_ sequence: UInt64, to url: URL) -> Bool {
        self.lock.lock()
        defer { self.lock.unlock() }
        return self.writtenSequenceByPath[url.path, default: 0] >= sequence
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
