import Foundation
import Testing
@testable import Specto

@Suite(.serialized, .tags(.service))
@MainActor
struct ScrobblingCoordinatorTests {
    // MARK: - Helpers

    private func makeTemporaryDirectory() throws -> URL {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ScrobblingCoordinatorTests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        return tempDir
    }

    private func cleanupDirectory(_ dir: URL) {
        try? FileManager.default.removeItem(at: dir)
    }

    private func waitUntil(
        timeout: Duration = .seconds(2),
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = ContinuousClock.now + timeout
        while !condition(), ContinuousClock.now < deadline {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    private func makeTrack(
        title: String = "Test Song",
        artist: String = "Test Artist",
        album: String? = "Test Album",
        duration: TimeInterval? = 200,
        timestamp: Date = Date()
    ) -> ScrobbleTrack {
        ScrobbleTrack(
            title: title,
            artist: artist,
            album: album,
            duration: duration,
            timestamp: timestamp
        )
    }

    // MARK: - ScrobbleTrack Tests

    @Test("ScrobbleTrack from Song captures correct metadata")
    func scrobbleTrackFromSong() {
        let song = TestFixtures.makeSong(
            id: "video123",
            title: "Blinding Lights",
            artistName: "The Weeknd",
            duration: 200
        )
        let timestamp = Date()
        let track = ScrobbleTrack(from: song, timestamp: timestamp)

        #expect(track.title == "Blinding Lights")
        #expect(track.artist == "The Weeknd")
        #expect(track.videoId == "video123")
        #expect(track.duration == 200)
        #expect(track.timestamp == timestamp)
    }

    @Test("ScrobbleTrack with nil album")
    func scrobbleTrackNilAlbum() {
        let song = TestFixtures.makeSong(title: "Test", artistName: "Artist")
        let track = ScrobbleTrack(from: song, timestamp: Date())

        // TestFixtures.makeSong doesn't set album
        #expect(track.album == nil)
    }

    @Test("ScrobbleTrack equality based on ID")
    func scrobbleTrackEquality() {
        let id = UUID()
        let timestamp = Date()
        let track1 = ScrobbleTrack(id: id, title: "Song", artist: "Artist", timestamp: timestamp)
        let track2 = ScrobbleTrack(id: id, title: "Song", artist: "Artist", timestamp: timestamp)
        let track3 = ScrobbleTrack(title: "Song", artist: "Artist", timestamp: timestamp)

        #expect(track1 == track2)
        #expect(track1 != track3) // Different UUID
    }

    // MARK: - ScrobbleResult Tests

    @Test("ScrobbleResult accepted")
    func scrobbleResultAccepted() {
        let track = self.makeTrack()
        let result = ScrobbleResult(track: track, accepted: true)

        #expect(result.accepted)
        #expect(result.errorMessage == nil)
        #expect(result.correctedArtist == nil)
        #expect(result.correctedTrack == nil)
    }

    @Test("ScrobbleResult rejected with message")
    func scrobbleResultRejected() {
        let track = self.makeTrack()
        let result = ScrobbleResult(
            track: track,
            accepted: false,
            errorMessage: "Track was ignored"
        )

        #expect(!result.accepted)
        #expect(result.errorMessage == "Track was ignored")
    }

    @Test("ScrobbleResult with corrections")
    func scrobbleResultCorrected() {
        let track = self.makeTrack()
        let result = ScrobbleResult(
            track: track,
            accepted: true,
            correctedArtist: "The Weeknd",
            correctedTrack: "Blinding Lights"
        )

        #expect(result.accepted)
        #expect(result.correctedArtist == "The Weeknd")
        #expect(result.correctedTrack == "Blinding Lights")
    }

    // MARK: - Queue Integration

    @Test("Queue enqueue and flush cycle")
    func queueEnqueueAndFlush() throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let queue = ScrobbleQueue(directory: dir)
        let track1 = self.makeTrack(title: "Song 1")
        let track2 = self.makeTrack(title: "Song 2")

        queue.enqueue(track1)
        queue.enqueue(track2)

        let batch = queue.dequeue(limit: 50)
        #expect(batch.count == 2)

        // Simulate successful submission
        let completedIds = Set(batch.map(\.id))
        queue.markCompleted(completedIds)

        #expect(queue.isEmpty)
    }

    // MARK: - ScrobbleTrack Codable

    @Test("ScrobbleTrack round-trips through JSON")
    func scrobbleTrackCodable() throws {
        let track = ScrobbleTrack(
            title: "Test Song",
            artist: "Test Artist",
            album: "Test Album",
            duration: 200,
            timestamp: Date(timeIntervalSince1970: 1_708_560_000),
            videoId: "abc123"
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        let data = try encoder.encode(track)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let decoded = try decoder.decode(ScrobbleTrack.self, from: data)

        #expect(decoded.title == track.title)
        #expect(decoded.artist == track.artist)
        #expect(decoded.album == track.album)
        #expect(decoded.duration == track.duration)
        #expect(decoded.timestamp == track.timestamp)
        #expect(decoded.videoId == track.videoId)
        #expect(decoded.id == track.id)
    }

    @Test("Queue flush is not scheduled without an eligible service")
    func queueFlushDormantWithoutEligibleService() throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let queue = ScrobbleQueue(directory: dir)
        queue.enqueue(self.makeTrack(title: "Queued"))

        let mockService = MockScrobbleService()
        mockService.authState = .disconnected

        let playerService = PlayerService()
        let settings = MockScrobblingSettings()
        settings.setServiceEnabled("Mock", true)
        defer { settings.setServiceEnabled("Mock", false) }

        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: settings,
            services: [mockService],
            queue: queue
        )

        coordinator.startMonitoring()
        defer { coordinator.stopMonitoring() }

        #expect(!coordinator.isQueueFlushScheduled)
    }

    @Test("Queue flush is one-shot scheduled only when service is eligible and queue has work")
    func queueFlushScheduledForEligiblePendingQueue() throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let queue = ScrobbleQueue(directory: dir)
        queue.enqueue(self.makeTrack(title: "Queued"))

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")

        let playerService = PlayerService()
        let settings = MockScrobblingSettings()
        settings.setServiceEnabled("Mock", true)
        defer { settings.setServiceEnabled("Mock", false) }

        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: settings,
            services: [mockService],
            queue: queue
        )

        coordinator.startMonitoring()
        defer { coordinator.stopMonitoring() }

        #expect(coordinator.isQueueFlushScheduled)
    }

    // MARK: - Fix #1: Only accepted tracks removed from queue

    @Test("FlushQueue only marks accepted tracks as completed, rejected stay in queue")
    func flushQueueOnlyRemovesAccepted() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let queue = ScrobbleQueue(directory: dir)
        let track1 = self.makeTrack(title: "Accepted")
        let track2 = self.makeTrack(title: "Rejected")
        let track3 = self.makeTrack(title: "Also Accepted")
        queue.enqueue(track1)
        queue.enqueue(track2)
        queue.enqueue(track3)

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        // Return mixed results: track1 accepted, track2 rejected, track3 accepted
        mockService.scrobbleResults = [
            ScrobbleResult(track: track1, accepted: true),
            ScrobbleResult(track: track2, accepted: false, errorMessage: "Ignored"),
            ScrobbleResult(track: track3, accepted: true),
        ]

        let playerService = PlayerService()
        let settings = MockScrobblingSettings()
        settings.setServiceEnabled("Mock", true)

        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: settings,
            services: [mockService],
            queue: queue
        )

        await coordinator.flushQueue()

        // Only the rejected track should remain in the queue
        #expect(queue.count == 1)
        #expect(queue.pendingTracks.first?.title == "Rejected")

        // Cleanup
        settings.setServiceEnabled("Mock", false)
    }

    // MARK: - Refused scrobbles and retry delay

    @Test("Scrobbles refused for good leave the queue and stop blocking later ones")
    func refusedScrobblesLeaveTheQueue() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        // A full batch of refused tracks in front of one that Last.fm would take.
        let refused = (0 ..< 50).map { self.makeTrack(title: "Refused \($0)") }
        let queue = ScrobbleQueue(directory: dir)
        for track in refused {
            queue.enqueue(track)
        }
        queue.enqueue(self.makeTrack(title: "Good"))

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        mockService.scrobbleResults = refused.map {
            ScrobbleResult(track: $0, accepted: false, isRefusedForGood: true)
        }
        let coordinator = ScrobblingCoordinator(
            playerService: PlayerService(),
            settingsManager: MockScrobblingSettings(enabledServices: ["Mock": true]),
            services: [mockService],
            queue: queue
        )

        await coordinator.flushQueue()
        #expect(queue.pendingTracks.map(\.title) == ["Good"])

        mockService.scrobbleResults = nil
        await coordinator.flushQueue()
        #expect(mockService.scrobbledBatches.last?.map(\.title) == ["Good"])
        #expect(queue.isEmpty)
    }

    @Test("A scrobble one service refuses stays queued for a service that failed")
    func refusedScrobbleWaitsForFailedService() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let track = self.makeTrack()
        let queue = ScrobbleQueue(directory: dir)
        queue.enqueue(track)

        let refusing = MockScrobbleService()
        refusing.authState = .connected(username: "testuser")
        refusing.scrobbleResults = [ScrobbleResult(track: track, accepted: false, isRefusedForGood: true)]
        let failing = MockScrobbleService()
        failing.authState = .connected(username: "testuser")
        failing.shouldThrowOnScrobble = ScrobbleError.serviceUnavailable
        let coordinator = ScrobblingCoordinator(
            playerService: PlayerService(),
            settingsManager: MockScrobblingSettings(enabledServices: ["Mock": true]),
            services: [refusing, failing],
            queue: queue
        )

        await coordinator.flushQueue()

        #expect(queue.count == 1)
    }

    @Test("Flushes that get nothing through wait longer, until one does or a new scrobble comes")
    func flushDelayGrowsWithoutProgress() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let queue = ScrobbleQueue(directory: dir)
        queue.enqueue(self.makeTrack())

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        mockService.shouldThrowOnScrobble = ScrobbleError.serviceUnavailable
        let coordinator = ScrobblingCoordinator(
            playerService: PlayerService(),
            settingsManager: MockScrobblingSettings(enabledServices: ["Mock": true]),
            services: [mockService],
            queue: queue
        )
        coordinator.startMonitoring()
        defer { coordinator.stopMonitoring() }
        #expect(coordinator.queueFlushDelay == .seconds(30))

        var delays: [Duration] = []
        for _ in 0 ..< 8 {
            await coordinator.flushQueue()
            delays.append(coordinator.queueFlushDelay)
        }
        let expected: [Duration] = [
            .seconds(60), .seconds(120), .seconds(240), .seconds(480),
            .seconds(960), .seconds(1920), .seconds(1920), .seconds(1920),
        ]
        #expect(delays == expected)

        coordinator.scheduleQueueFlushIfNeeded()
        #expect(coordinator.queueFlushDelay == .seconds(30))
        #expect(coordinator.isQueueFlushScheduled)

        await coordinator.flushQueue()
        mockService.shouldThrowOnScrobble = nil
        await coordinator.flushQueue()
        #expect(queue.isEmpty)
        #expect(coordinator.queueFlushDelay == .seconds(30))
    }

    // MARK: - Playback observation

    @Test("Playback is observed only while a service is connected")
    func playbackObservedOnlyWithConnectedService() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        let settings = MockScrobblingSettings(scrobblePercentThreshold: 0.01)
        let playerService = PlayerService()
        playerService.currentTrack = TestFixtures.makeSong(id: "song1", title: "Song", duration: 100)
        playerService.state = .playing
        playerService.duration = 100
        playerService.setPlaybackStateVideoId("song1")
        let queue = ScrobbleQueue(directory: dir)
        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: settings,
            services: [mockService],
            queue: queue
        )
        coordinator.startMonitoring()
        defer { coordinator.stopMonitoring() }

        let checksBeforePlayback = settings.serviceEnabledChecks
        for tick in 1 ... 5 {
            playerService.progress = Double(tick)
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(settings.serviceEnabledChecks == checksBeforePlayback)
        #expect(coordinator.currentTrackVideoId == nil)

        settings.setServiceEnabled("Mock", true)
        await self.waitUntil { coordinator.currentTrackVideoId == "song1" }
        playerService.progress = 6.5
        await self.waitUntil { queue.count == 1 }
        #expect(queue.count == 1)
    }

    // MARK: - Fix #7: CancellationError handled in flushQueue

    @Test("FlushQueue stops processing on CancellationError")
    func flushQueueHandlesCancellation() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let queue = ScrobbleQueue(directory: dir)
        let track = self.makeTrack(title: "Track")
        queue.enqueue(track)

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        mockService.shouldThrowOnScrobble = CancellationError()

        let playerService = PlayerService()
        let settings = MockScrobblingSettings()
        settings.setServiceEnabled("Mock", true)

        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: settings,
            services: [mockService],
            queue: queue
        )

        await coordinator.flushQueue()

        // Track should remain in queue (not marked completed on cancellation)
        #expect(queue.count == 1)

        // Cleanup
        settings.setServiceEnabled("Mock", false)
    }

    // MARK: - Fix #2: Replay detection

    @Test("A regular-track replay replaces the tracker and can scrobble again")
    func regularTrackReplayStartsFresh() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        let settings = MockScrobblingSettings()
        let originalPercent = settings.scrobblePercentThreshold
        let originalMinSeconds = settings.scrobbleMinSeconds
        settings.scrobblePercentThreshold = 0.01
        settings.scrobbleMinSeconds = 240
        settings.setServiceEnabled("Mock", true)
        defer {
            settings.scrobblePercentThreshold = originalPercent
            settings.scrobbleMinSeconds = originalMinSeconds
            settings.setServiceEnabled("Mock", false)
        }

        let playerService = PlayerService()
        playerService.currentTrack = TestFixtures.makeSong(id: "song1", title: "Regular Song", duration: 100)
        playerService.state = .playing
        playerService.duration = 100
        playerService.setPlaybackStateVideoId("song1")
        let queue = ScrobbleQueue(directory: dir)
        var now = Date(timeIntervalSince1970: 1000)
        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: settings,
            services: [mockService],
            queue: queue,
            now: { now }
        )
        coordinator.startMonitoring()
        defer { coordinator.stopMonitoring() }

        playerService.progress = 0.1
        await self.waitUntil { mockService.nowPlayingTracks.count == 1 }
        playerService.progress = 1.1
        await self.waitUntil { queue.count == 1 }
        let firstTimestamp = try #require(queue.pendingTracks.first?.timestamp)

        now = now.addingTimeInterval(1)
        playerService.progress = 50
        try await Task.sleep(for: .milliseconds(20))
        // A few seconds back is a seek, not a replay.
        playerService.progress = 47
        try await Task.sleep(for: .milliseconds(20))
        #expect(mockService.nowPlayingTracks.count == 1)
        playerService.progress = 0.1
        await self.waitUntil { mockService.nowPlayingTracks.count == 2 }
        playerService.progress = 1.1
        await self.waitUntil { queue.count == 2 }

        #expect(queue.pendingTracks.last?.timestamp == now)
        #expect(queue.pendingTracks.last?.timestamp != firstTimestamp)
    }

    @Test("Stopping and restarting monitoring preserves the same regular play latch")
    func monitoringRestartPreservesRegularPlay() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        let settings = MockScrobblingSettings(scrobblePercentThreshold: 0.01)
        settings.setServiceEnabled("Mock", true)
        let playerService = PlayerService()
        playerService.currentTrack = TestFixtures.makeSong(id: "song1", title: "Regular Song", duration: 100)
        playerService.state = .playing
        playerService.duration = 100
        playerService.setPlaybackStateVideoId("song1")
        let queue = ScrobbleQueue(directory: dir)
        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: settings,
            services: [mockService],
            queue: queue
        )

        coordinator.startMonitoring()
        playerService.progress = 0.1
        await self.waitUntil { mockService.nowPlayingTracks.count == 1 }
        playerService.progress = 1.1
        await self.waitUntil { queue.count == 1 }

        coordinator.stopMonitoring(finalizeCurrentTrack: false)
        coordinator.startMonitoring()
        defer { coordinator.stopMonitoring() }
        playerService.progress = 2.1
        try await Task.sleep(for: .milliseconds(50))

        #expect(queue.count == 1)
    }

    @Test("A new title under the same video ID scrobbles as a play of its own")
    func titleChangeUnderSameVideoIdStartsNewPlay() async throws {
        let dir = try self.makeTemporaryDirectory()
        defer { self.cleanupDirectory(dir) }

        let mockService = MockScrobbleService()
        mockService.authState = .connected(username: "testuser")
        let playerService = PlayerService()
        playerService.currentTrack = TestFixtures.makeSong(id: "stale", title: "Song A", duration: 100)
        playerService.updatePlaybackState(isPlaying: true, progress: 0, duration: 100, observedVideoId: "stale")
        let queue = ScrobbleQueue(directory: dir)
        let coordinator = ScrobblingCoordinator(
            playerService: playerService,
            settingsManager: MockScrobblingSettings(
                scrobblePercentThreshold: 0.01,
                enabledServices: ["Mock": true]
            ),
            services: [mockService],
            queue: queue
        )
        coordinator.startMonitoring()
        defer { coordinator.stopMonitoring() }

        playerService.updatePlaybackState(isPlaying: true, progress: 1.5, duration: 100, observedVideoId: "stale")
        await self.waitUntil { queue.count == 1 }

        // The same title again is still the same play.
        playerService.currentTrack = TestFixtures.makeSong(id: "stale", title: "Song A", duration: 100)
        coordinator.pollPlayerState()
        playerService.updatePlaybackState(isPlaying: true, progress: 3, duration: 100, observedVideoId: "stale")
        try await Task.sleep(for: .milliseconds(20))
        #expect(queue.count == 1)

        playerService.currentTrack = TestFixtures.makeSong(id: "stale", title: "Song B", duration: 100)
        coordinator.pollPlayerState()
        playerService.updatePlaybackState(isPlaying: true, progress: 0, duration: 100, observedVideoId: "stale")
        try await Task.sleep(for: .milliseconds(20))
        playerService.updatePlaybackState(isPlaying: true, progress: 1.5, duration: 100, observedVideoId: "stale")
        await self.waitUntil { queue.count == 2 }

        #expect(queue.pendingTracks.map(\.title) == ["Song A", "Song B"])
    }
}
