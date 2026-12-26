import Foundation

// MARK: - Queue Flush

extension ScrobblingCoordinator {
    /// Delay before the next flush: 30 seconds, doubling up to 32 minutes while nothing gets through.
    var queueFlushDelay: Duration {
        .seconds(30 << min(self.flushesWithoutProgress, 6))
    }

    /// Schedules a flush for a new scrobble or a service that became available, which also ends
    /// the longer waits left by earlier failures.
    func scheduleQueueFlushIfNeeded() {
        if self.flushesWithoutProgress > 0 {
            self.flushesWithoutProgress = 0
            if !self.isFlushingQueue {
                self.cancelQueueFlush()
            }
        }
        self.scheduleQueueFlush()
    }

    func cancelQueueFlush() {
        self.flushTaskGeneration += 1
        self.flushTask?.cancel()
        self.flushTask = nil
    }

    private func scheduleQueueFlush() {
        guard self.isMonitoring,
              self.hasAnyEnabledConnectedService,
              !self.queue.isEmpty
        else {
            self.cancelQueueFlush()
            return
        }

        guard self.flushTask == nil || self.flushTask?.isCancelled == true else { return }

        self.flushTaskGeneration += 1
        let generation = self.flushTaskGeneration
        let delay = self.queueFlushDelay
        self.flushTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                guard let self, self.flushTaskGeneration == generation else { return }
                self.flushTask = nil
                return
            }

            guard let self, self.isMonitoring, self.flushTaskGeneration == generation else { return }
            await self.flushQueue()
            guard self.isMonitoring, self.flushTaskGeneration == generation else { return }
            self.flushTask = nil
            self.scheduleQueueFlush()
        }
    }

    /// Exposed for focused tests; true only when there is pending queue work eligible for a one-shot flush.
    var isQueueFlushScheduled: Bool {
        guard let flushTask else { return false }
        return !flushTask.isCancelled
    }

    /// Flushes pending scrobbles from the queue to all enabled services.
    /// Services deduplicate naturally (e.g., Last.fm ignores duplicate artist+track+timestamp).
    func flushQueue() async {
        guard self.hasAnyEnabledConnectedService else { return }
        guard !self.queue.isEmpty else { return }

        // Prune expired entries first
        self.queue.pruneExpired()

        let batch = self.queue.dequeue(limit: 50)
        guard !batch.isEmpty else { return }

        self.logger.debug("Flushing \(batch.count) scrobbles from queue")
        self.isFlushingQueue = true
        defer { self.isFlushingQueue = false }
        // Counted before sending, so that a scrobble arriving meanwhile resets it.
        self.flushesWithoutProgress += 1

        // Submit to all enabled+connected services. Services deduplicate, so
        // re-submitting to a service that already accepted is safe (Option A).
        var acceptedIds = Set<UUID>()
        // Only what every service refused for good is given up on.
        var refusedIds = Set(batch.map(\.id))

        for service in self.enabledConnectedServices {
            var refusedByService = Set<UUID>()
            defer { refusedIds.formIntersection(refusedByService) }
            do {
                let results = try await service.scrobble(batch)
                refusedByService = Set(results.filter(\.isRefusedForGood).map(\.track.id))

                let accepted = results.filter(\.accepted)
                if !accepted.isEmpty {
                    acceptedIds.formUnion(accepted.map(\.track.id))
                    self.logger.info("Flushed \(accepted.count)/\(batch.count) scrobbles to \(service.serviceName)")
                }

                // Log rejected scrobbles
                let rejected = results.filter { !$0.accepted }
                for result in rejected {
                    self.logger.warning("Scrobble rejected by \(service.serviceName): \(result.track.title) - \(result.errorMessage ?? "unknown reason")")
                }
            } catch is CancellationError {
                return
            } catch let error as ScrobbleError {
                switch error {
                case .rateLimited:
                    self.logger.warning("\(service.serviceName) rate limited during flush, will retry next cycle")
                case .sessionExpired:
                    self.logger.warning("\(service.serviceName) session expired during flush, scrobbles kept in queue")
                default:
                    self.logger.error("\(service.serviceName) flush failed: \(error.localizedDescription)")
                }
            } catch {
                self.logger.error("\(service.serviceName) flush failed with unexpected error: \(error.localizedDescription)")
            }
        }

        // Tracks rejected for a reason that can pass remain in the queue for retry.
        let finishedIds = acceptedIds.union(refusedIds)
        if !finishedIds.isEmpty {
            self.queue.markCompleted(finishedIds)
            self.flushesWithoutProgress = 0
        }
    }
}
