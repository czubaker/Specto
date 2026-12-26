#if os(macOS)
    import AppKit
#else
    import UIKit
#endif
import CoreGraphics
import CryptoKit
import Foundation
import ImageIO

// MARK: - ImageCache

/// Thread-safe image cache with memory and disk caching.
actor ImageCache {
    static let shared = ImageCache()

    /// Maximum concurrent network fetches during prefetching.
    private static let maxConcurrentPrefetch = 4

    /// Maximum size of the decoded images kept in memory, in bytes.
    private static let memoryCacheLimit: Int = {
        #if os(macOS)
            160 * 1024 * 1024
        #elseif os(watchOS)
            16 * 1024 * 1024
        #else
            64 * 1024 * 1024
        #endif
    }()

    /// Maximum disk cache size in bytes (200MB).
    private static let defaultMaxDiskCacheSize: Int64 = 200 * 1024 * 1024

    /// Images are kept on disk here already; `URLSession.shared` would write each one to
    /// `URLCache` as well.
    private static let defaultSession: URLSession = {
        let configuration = URLSessionConfiguration.default
        configuration.urlCache = nil
        return URLSession(configuration: configuration)
    }()

    /// How old a file's modification date may be before reading the file renews it.
    private static let diskUseDateInterval: TimeInterval = 24 * 60 * 60

    /// Reconcile the approximate disk-size counter periodically to account for
    /// external changes without scanning the cache directory after every write.
    private static let defaultDiskEvictionWriteThreshold = 32

    // swiftformat:disable modifierOrder
    /// `NSCache` is thread-safe, so the memory tier can be read synchronously
    /// from the main thread (see `cachedImage(for:targetSize:)`) without an
    /// actor hop — AppKit cells that are rebuilt during scrolling rely on that.
    nonisolated(unsafe) private let memoryCache = NSCache<NSString, PlatformImage>()
    // swiftformat:enable modifierOrder
    /// Keyed by URL + target size (the memory-cache key), so an in-flight
    /// 320×180 fetch is not awaited by a 1280×720 request and handed back the
    /// small downsampled image.
    private var inFlight: [NSString: Task<PlatformImage?, Never>] = [:]
    private var rawDataInFlight: [String: Task<Data?, Never>] = [:]
    private let fileManager = FileManager.default
    private let session: URLSession
    private let diskCacheURL: URL
    private let maxDiskCacheSize: Int64
    private let diskEvictionWriteThreshold: Int
    private var estimatedDiskCacheSize: Int64?
    private var writesSinceDiskEvictionCheck = 0
    private var diskEvictionTask: Task<Void, Never>?
    private(set) var diskCacheSizeScanCountForTesting = 0

    init(
        diskCacheURL: URL? = nil,
        maxDiskCacheSize: Int64 = ImageCache.defaultMaxDiskCacheSize,
        initialEstimatedDiskCacheSize: Int64? = nil,
        diskEvictionWriteThreshold: Int = ImageCache.defaultDiskEvictionWriteThreshold,
        startsEvictionTask: Bool = true,
        monitorsMemoryPressure: Bool = true,
        session: URLSession = ImageCache.defaultSession
    ) {
        self.memoryCache.countLimit = 200
        self.memoryCache.totalCostLimit = Self.memoryCacheLimit

        // Set up disk cache directory
        if let diskCacheURL {
            self.diskCacheURL = diskCacheURL
        } else {
            let cacheDir = self.fileManager.urls(for: .cachesDirectory, in: .userDomainMask).first!
            self.diskCacheURL = cacheDir.appendingPathComponent("com.czubaker.specto.imagecache", isDirectory: true)
        }
        self.maxDiskCacheSize = maxDiskCacheSize
        self.diskEvictionWriteThreshold = max(1, diskEvictionWriteThreshold)
        self.estimatedDiskCacheSize = initialEstimatedDiskCacheSize
        self.session = session
        try? self.fileManager.createDirectory(at: self.diskCacheURL, withIntermediateDirectories: true)

        // Set up memory pressure monitoring.
        if monitorsMemoryPressure {
            Self.setupMemoryPressureMonitoring(cache: self)
        }

        // Evict disk cache if needed on startup and initialize the size estimate.
        // Perform file system I/O off the main actor.
        if startsEvictionTask {
            Task(priority: .utility) {
                await self.scheduleDiskEviction(force: true)
            }
        }
    }

    /// Sets up monitoring for system memory pressure notifications.
    private static func setupMemoryPressureMonitoring(cache: ImageCache) {
        // Use DispatchSource for memory pressure monitoring
        let source = DispatchSource.makeMemoryPressureSource(eventMask: [.warning, .critical], queue: .main)
        source.setEventHandler {
            Task {
                await cache.clearMemoryCache()
            }
        }
        source.resume()
        // Store the source to prevent deallocation
        Self.memoryPressureSource = source
    }

    // swiftformat:disable modifierOrder
    /// Dispatch source for memory pressure monitoring.
    nonisolated(unsafe) private static var memoryPressureSource: DispatchSourceMemoryPressure?
    // swiftformat:enable modifierOrder

    /// Fetches an image from cache or network.
    /// - Parameters:
    ///   - url: The URL of the image to fetch.
    ///   - targetSize: Optional target size for downsampling. If provided, the image will be
    ///                 downsampled to fit this size, significantly reducing memory usage.
    /// Synchronous memory-cache lookup; returns nil on a miss without loading.
    nonisolated func cachedImage(for url: URL, targetSize: CGSize? = nil) -> PlatformImage? {
        self.memoryCache.object(forKey: Self.memoryKey(for: url, targetSize: targetSize))
    }

    func image(for url: URL, targetSize: CGSize? = nil) async -> PlatformImage? {
        // Memory cache is keyed by URL *and* target size: the same thumbnail is
        // requested at different sizes (Home cards at 320×180, the watch
        // placeholder at 1280×720). Keying by URL alone let the first small
        // decode satisfy a later large request, leaving the large view blurry.
        let memoryKey = Self.memoryKey(for: url, targetSize: targetSize)
        if let cached = memoryCache.object(forKey: memoryKey) {
            return cached
        }

        // Coalesce concurrent cold requests for the same URL+size BEFORE any
        // suspension point. The disk read runs off the actor (so decodes
        // parallelize across cores), but registering the in-flight task first
        // means two callers — e.g. the first-screen prefetch and a visible card
        // — share one disk read + at most one network download instead of
        // racing past each other and both downloading.
        if let existing = inFlight[memoryKey] {
            return await existing.value
        }

        let task = Task<PlatformImage?, Never> { [self] in
            // Disk holds the raw bytes (URL-keyed) and re-decodes at the
            // requested size, so different sizes share one download but get
            // distinct decodes. loadFromDisk is nonisolated (immutable state),
            // run detached so the decode does not serialize on the actor.
            var decoded: DecodedImage?
            if self.rawDataInFlight[self.cacheKey(for: url)] == nil {
                decoded = await Task.detached(priority: .userInitiated) {
                    self.loadFromDisk(url: url, targetSize: targetSize)
                }.value
            }
            // Cold miss: download raw bytes once per URL, then decode independently per target size.
            if decoded == nil, let data = await self.rawImageData(for: url) {
                decoded = await Task.detached(priority: .userInitiated) {
                    Self.decode(data, targetSize: targetSize)
                }.value
            }
            guard let decoded else { return nil }
            self.memoryCache.setObject(decoded.image, forKey: memoryKey, cost: decoded.cost)
            return decoded.image
        }

        self.inFlight[memoryKey] = task
        let result = await task.value
        self.inFlight.removeValue(forKey: memoryKey)
        return result
    }

    /// Memory-cache key combining the URL with the requested decode size, so
    /// decodes at different sizes for the same URL do not evict one another.
    private static func memoryKey(for url: URL, targetSize: CGSize?) -> NSString {
        guard let targetSize else { return url.absoluteString as NSString }
        return "\(url.absoluteString)@\(Int(targetSize.width))x\(Int(targetSize.height))" as NSString
    }

    private static func isSuccessfulResponse(_ response: URLResponse) -> Bool {
        guard let httpResponse = response as? HTTPURLResponse else { return true }
        return (200 ..< 300).contains(httpResponse.statusCode)
    }

    private func rawImageData(for url: URL) async -> Data? {
        let key = self.cacheKey(for: url)
        if let existing = self.rawDataInFlight[key] {
            return await existing.value
        }

        let task = Task<Data?, Never> { [session] in
            do {
                let (data, response) = try await session.data(from: url)
                guard Self.isSuccessfulResponse(response) else { return nil }
                return data
            } catch {
                return nil
            }
        }
        self.rawDataInFlight[key] = task
        guard let data = await task.value else {
            self.rawDataInFlight.removeValue(forKey: key)
            return nil
        }
        // The entry stays until the file is there, so a later request finds the bytes in one of
        // the two and never downloads them again.
        Task(priority: .utility) {
            await self.saveToDisk(url: url, data: data)
            self.rawDataInFlight.removeValue(forKey: key)
        }
        return data
    }

    private static func uniqued(_ urls: [URL]) -> [URL] {
        var seen = Set<URL>()
        return urls.filter { seen.insert($0).inserted }
    }

    /// Prefetches images with controlled concurrency to avoid network congestion.
    /// Supports cooperative cancellation from SwiftUI's structured concurrency.
    /// - Parameters:
    ///   - urls: URLs to prefetch.
    ///   - targetSize: Optional target size for downsampling.
    ///   - maxConcurrent: Maximum number of concurrent fetches (default: 4).
    func prefetch(urls: [URL], targetSize: CGSize? = nil, maxConcurrent: Int = maxConcurrentPrefetch) async {
        let urls = Self.uniqued(urls)
        let maxConcurrent = max(1, maxConcurrent)

        // Use structured concurrency directly - cancellation propagates automatically
        // when SwiftUI's .task is cancelled (view disappears or id changes)
        await withTaskGroup(of: Void.self) { group in
            var inProgress = 0
            for url in urls {
                // Check cancellation before starting new work
                guard !Task.isCancelled else { break }

                // Skip if already in memory cache
                if self.memoryCache.object(forKey: Self.memoryKey(for: url, targetSize: targetSize)) != nil {
                    continue
                }

                // Wait for a slot if we're at capacity
                if inProgress >= maxConcurrent {
                    await group.next()
                    inProgress -= 1
                }

                group.addTask(priority: .utility) {
                    guard !Task.isCancelled else { return }
                    _ = await self.image(for: url, targetSize: targetSize)
                }
                inProgress += 1
            }
            // Wait for remaining tasks (will be cancelled if parent is cancelled)
            await group.waitForAll()
        }
    }

    // MARK: - Image Creation with Downsampling

    private struct DecodedImage {
        let image: PlatformImage
        /// Bytes the decoded pixels take in memory.
        let cost: Int
    }

    private static func decode(_ data: Data, targetSize: CGSize?) -> DecodedImage? {
        guard let image = self.createImage(from: data, targetSize: targetSize) else { return nil }
        #if os(macOS)
            let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil)
        #else
            let cgImage = image.cgImage
        #endif
        return DecodedImage(image: image, cost: cgImage.map { $0.bytesPerRow * $0.height } ?? data.count)
    }

    /// Creates an image from data, optionally downsampling for memory efficiency.
    private static func createImage(from data: Data, targetSize: CGSize?) -> PlatformImage? {
        guard let targetSize else {
            return PlatformImage(data: data)
        }

        // Use ImageIO for memory-efficient downsampling
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false,
        ]

        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return PlatformImage(data: data)
        }

        let maxDimension = max(targetSize.width, targetSize.height) * 2 // Account for Retina
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxDimension,
        ]

        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(
            source, 0, downsampleOptions as CFDictionary
        )
        else {
            return PlatformImage(data: data)
        }

        return PlatformImage.decoded(cgImage)
    }

    /// Clears the memory cache.
    func clearMemoryCache() {
        self.memoryCache.removeAllObjects()
        self.inFlight.removeAll()
        self.rawDataInFlight.removeAll()
    }

    /// Clears both memory and disk caches.
    func clearAllCaches() {
        self.clearMemoryCache()
        try? self.fileManager.removeItem(at: self.diskCacheURL)
        try? self.fileManager.createDirectory(at: self.diskCacheURL, withIntermediateDirectories: true)
        self.estimatedDiskCacheSize = 0
    }

    /// Returns the total size of the disk cache in bytes.
    func diskCacheSize() -> Int64 {
        let size = self.scanDiskCacheSize()
        self.estimatedDiskCacheSize = size
        return size
    }

    private func scanDiskCacheSize() -> Int64 {
        self.diskCacheSizeScanCountForTesting += 1
        var totalSize: Int64 = 0
        guard let enumerator = fileManager.enumerator(
            at: diskCacheURL,
            includingPropertiesForKeys: [.fileSizeKey],
            options: [.skipsHiddenFiles]
        ) else {
            return 0
        }
        for case let fileURL as URL in enumerator {
            if let fileSize = try? fileURL.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                totalSize += Int64(fileSize)
            }
        }
        return totalSize
    }

    // MARK: - Disk Cache Helpers

    // swiftformat:disable modifierOrder
    nonisolated private func cacheKey(for url: URL) -> String {
        let data = Data(url.absoluteString.utf8)
        let hash = SHA256.hash(data: data)
        return hash.compactMap { String(format: "%02x", $0) }.joined()
    }

    nonisolated private func diskCachePath(for url: URL) -> URL {
        self.diskCacheURL.appendingPathComponent(self.cacheKey(for: url))
    }

    /// Reads and decodes a cached image off the actor. `nonisolated` so warm
    /// disk hits — `Data(contentsOf:)` plus the ImageIO downsample in
    /// `createImage` — run concurrently across cores instead of serializing on
    /// the `ImageCache` actor (every visible card used to queue its decode
    /// behind the others). Touches only immutable state (`diskCacheURL`).
    nonisolated private func loadFromDisk(url: URL, targetSize: CGSize? = nil) -> DecodedImage? {
        let path = self.diskCachePath(for: url)
        guard let data = try? Data(contentsOf: path) else {
            return nil
        }
        // Eviction removes the files with the oldest modification date first.
        if let date = try? path.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
           date.timeIntervalSinceNow < -Self.diskUseDateInterval
        {
            try? FileManager.default.setAttributes([.modificationDate: Date()], ofItemAtPath: path.path)
        }
        return Self.decode(data, targetSize: targetSize)
    }

    // swiftformat:enable modifierOrder

    private func saveToDisk(url: URL, data: Data) async {
        let path = self.diskCachePath(for: url)
        let previousSize = await Task.detached(priority: .utility) { () -> Int64? in
            let previousSize = (try? path.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            do {
                try data.write(to: path, options: .atomic)
            } catch {
                return nil
            }
            return Int64(previousSize)
        }.value
        guard let previousSize else { return }

        if let estimatedDiskCacheSize {
            self.estimatedDiskCacheSize = max(0, estimatedDiskCacheSize - previousSize + Int64(data.count))
            self.writesSinceDiskEvictionCheck += 1
            self.scheduleDiskEvictionIfNeededAfterWrite()
        } else {
            // First write before the startup/lazy size scan completes. Coalesce a
            // single forced reconciliation instead of scanning on every save.
            self.scheduleDiskEviction(force: true)
        }
    }

    private func scheduleDiskEvictionIfNeededAfterWrite() {
        guard let estimatedDiskCacheSize else {
            self.scheduleDiskEviction(force: true)
            return
        }

        let shouldReconcile = self.writesSinceDiskEvictionCheck >= self.diskEvictionWriteThreshold
        let shouldEvict = estimatedDiskCacheSize > self.maxDiskCacheSize
        if shouldReconcile || shouldEvict {
            self.scheduleDiskEviction(force: shouldReconcile)
        }
    }

    private func scheduleDiskEviction(force: Bool = false) {
        if self.diskEvictionTask != nil {
            return
        }
        if !force, let estimatedDiskCacheSize, estimatedDiskCacheSize <= self.maxDiskCacheSize {
            return
        }

        let task = Task(priority: .utility) {
            await self.evictDiskCacheIfNeeded(force: force)
        }
        self.diskEvictionTask = task
    }

    // MARK: - Disk Cache Eviction

    /// Metadata for a cached file used during eviction.
    private struct CachedFileInfo {
        let url: URL
        let modificationDate: Date
        let fileSize: Int64
    }

    /// Brings the disk cache back under its limit, least recently used files first.
    private func evictDiskCacheIfNeeded(force: Bool = false) async {
        defer {
            self.diskEvictionTask = nil
            self.writesSinceDiskEvictionCheck = 0
        }

        if !force, let estimatedDiskCacheSize, estimatedDiskCacheSize <= self.maxDiskCacheSize {
            return
        }

        self.diskCacheSizeScanCountForTesting += 1
        let size = await Task.detached(priority: .utility) { [diskCacheURL, maxDiskCacheSize] in
            Self.removeOldestFiles(in: diskCacheURL, limit: maxDiskCacheSize)
        }.value
        if let size {
            self.estimatedDiskCacheSize = size
        }
    }

    /// Removes the oldest files when the directory is over the limit, down to 85 % of it: freeing
    /// only the excess would make nearly every later write list the whole directory again.
    /// - Returns: The size of the files left, or nil when the directory can't be read.
    private static func removeOldestFiles(in directory: URL, limit: Int64) -> Int64? {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: [.skipsHiddenFiles]
        ) else { return nil }

        let files = urls.compactMap { url -> CachedFileInfo? in
            guard let values = try? url.resourceValues(forKeys: keys),
                  let date = values.contentModificationDate,
                  let size = values.fileSize
            else { return nil }
            return CachedFileInfo(url: url, modificationDate: date, fileSize: Int64(size))
        }
        var size = files.reduce(Int64(0)) { $0 + $1.fileSize }
        guard size > limit else { return size }

        for file in files.sorted(by: { $0.modificationDate < $1.modificationDate }) {
            guard size > limit * 85 / 100 else { break }
            if (try? FileManager.default.removeItem(at: file.url)) != nil {
                size -= file.fileSize
            }
        }
        return size
    }

    func saveToDiskForTesting(url: URL, data: Data) async {
        await self.saveToDisk(url: url, data: data)
    }

    func estimatedDiskCacheSizeForTesting() -> Int64? {
        self.estimatedDiskCacheSize
    }

    func evictDiskCacheIfNeededForTesting(force: Bool = false) async {
        await self.evictDiskCacheIfNeeded(force: force)
    }

    func waitForScheduledDiskEvictionForTesting() async {
        guard let task = self.diskEvictionTask else { return }
        await task.value
    }

    func diskCachePathForTesting(url: URL) -> URL {
        self.diskCachePath(for: url)
    }
}
