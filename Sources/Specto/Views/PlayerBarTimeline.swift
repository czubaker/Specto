import SwiftUI

// MARK: - PlayerBarSeekController

/// Seek and elapsed-time state shared by the player bar's progress-dependent leaf views.
///
/// `PlayerBar` owns this object but never reads its properties in `body`, so playback
/// progress ticks only invalidate the leaf views that display progress
/// (`PlayerBarTimelineLane`, `PlayerBarMixTracksMenu`) instead of the whole bar.
@MainActor
@Observable
final class PlayerBarSeekController {
    /// Normalized seek fraction (0...1) for smooth dragging; `performSeek` converts to seconds.
    var seekValue: Double = 0
    private(set) var isSeeking = false
    private(set) var hold = PlayerBarSeekHold()
    private(set) var formattedProgress = "0:00"
    private(set) var formattedRemaining = "-0:00"
    /// Identifier of the mix segment under the playhead; changes only at segment boundaries.
    private(set) var currentSegmentID: String?

    /// Last integer second of progress to reduce string formatting frequency.
    @ObservationIgnored private var lastProgressSecond = -1

    func displayProgress(observedProgress: TimeInterval) -> TimeInterval {
        self.hold.displayProgress(observedProgress: observedProgress)
    }

    /// Fraction (0...1) to render: the live drag value while seeking, otherwise actual progress.
    func displayFraction(progress: TimeInterval, duration: TimeInterval) -> Double {
        if self.isSeeking {
            return min(max(0, self.seekValue), 1)
        }
        guard duration > 0 else { return 0 }
        return min(max(0, self.displayProgress(observedProgress: progress) / duration), 1)
    }

    func progressDidChange(_ progress: TimeInterval, duration: TimeInterval) {
        self.reconcileHold(observedProgress: progress)
        let displayProgress = self.displayProgress(observedProgress: progress)

        if !self.isSeeking, !self.hold.isActive, duration > 0 {
            self.seekValue = displayProgress / duration
        }

        let currentSecond = Int(displayProgress)
        if currentSecond != self.lastProgressSecond {
            self.lastProgressSecond = currentSecond
            self.updateFormattedTimes(progress: displayProgress, duration: duration)
        }
    }

    func durationDidChange(_ duration: TimeInterval, progress: TimeInterval) {
        self.reconcileHold(observedProgress: progress)
        let displayProgress = self.displayProgress(observedProgress: progress)
        if !self.isSeeking, !self.hold.isActive, duration > 0 {
            self.seekValue = displayProgress / duration
        }
        self.updateFormattedTimes(progress: displayProgress, duration: duration)
    }

    func updateCurrentSegment(fraction: Double, segments: [PlayerBarProgressSegment]) {
        self.currentSegmentID = PlayerBarProgressLane.segment(at: fraction, in: segments)?.id
    }

    func scrub(to fraction: Double) {
        self.isSeeking = true
        self.seekValue = fraction
    }

    /// Ends a drag that never reached `performSeek`, e.g. because the lane was removed mid-drag.
    func cancelScrub() {
        self.isSeeking = false
    }

    #if os(macOS)
        // The music player's seeks; the YouTube bar seeks through its own lane.

        /// Performs the actual seek operation after slider interaction ends.
        func performSeek(playerService: PlayerService) {
            guard self.isSeeking, Self.canSeek(playerService) else { return }
            let duration = playerService.duration
            let seekTime = self.seekValue * duration
            let holdID = self.hold.begin(target: seekTime)
            self.updateFormattedTimes(progress: seekTime, duration: duration)
            self.isSeeking = false

            Task {
                await playerService.seek(to: seekTime)
            }
            Task { @MainActor in
                try? await Task.sleep(for: PlayerBarSeekHold.timeout)
                if self.hold.clearIfCurrent(holdID) {
                    self.syncFromDisplayedProgress(playerService: playerService)
                }
            }
        }

        func seek(to segment: PlayerBarProgressSegment, playerService: PlayerService) {
            guard Self.canSeek(playerService) else { return }
            // Segment boundaries and `seekValue` use the same normalized 0...1 coordinate space.
            self.scrub(to: segment.start)
            self.performSeek(playerService: playerService)
        }

        func clearHold(playerService: PlayerService) {
            self.hold.clear()
            self.isSeeking = false
            self.syncFromDisplayedProgress(playerService: playerService)
        }

        func syncFromDisplayedProgress(playerService: PlayerService) {
            let duration = playerService.duration
            let displayProgress = self.displayProgress(observedProgress: playerService.progress)
            self.seekValue = duration > 0 ? displayProgress / duration : 0
            self.updateFormattedTimes(progress: displayProgress, duration: duration)
        }
    #endif

    /// Reconciles a copy so observers are only notified when the hold actually changes;
    /// calling a mutating method on the stored property notifies on every progress tick.
    private func reconcileHold(observedProgress: TimeInterval) {
        var hold = self.hold
        hold.reconcile(observedProgress: observedProgress)
        if hold != self.hold {
            self.hold = hold
        }
    }

    private func updateFormattedTimes(progress: TimeInterval, duration: TimeInterval) {
        self.formattedProgress = Self.formatTime(progress)
        self.formattedRemaining = "-\(Self.formatTime(max(0, duration - progress)))"
    }

    #if os(macOS)
        static func canSeek(_ playerService: PlayerService) -> Bool {
            playerService.currentTrack != nil
                && playerService.duration > 0
                && !playerService.isCurrentItemLive
                && !playerService.isShowingAd
        }
    #endif

    static func formatTime(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let totalSeconds = Int(seconds)
        let hours = totalSeconds / 3600
        let mins = (totalSeconds % 3600) / 60
        let secs = totalSeconds % 60

        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        } else {
            return String(format: "%d:%02d", mins, secs)
        }
    }

    /// Sub-track segments for the seek bar, derived from the now-playing tracklist.
    /// Empty for regular songs and live streams, which renders the standard single-track lane.
    static func progressSegments(
        tracklist: MixTracklist?,
        duration: TimeInterval,
        isLive: Bool
    ) -> [PlayerBarProgressSegment] {
        guard let tracklist, duration > 0, !isLive else { return [] }

        let entries = tracklist.entries
        let count = entries.count
        return entries.enumerated().map { index, entry in
            let end = entry.endTime ?? duration
            return PlayerBarProgressSegment(
                id: entry.id.uuidString,
                start: entry.startTime / duration,
                end: end / duration,
                index: index,
                count: count,
                title: entry.title,
                subtitle: entry.artist,
                rangeText: "\(Self.formatTime(entry.startTime)) – \(Self.formatTime(end))"
            )
        }
    }
}
