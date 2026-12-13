import SwiftUI

// MARK: - PlayerBarTimelineLane

/// The player bar's seek lane. This is the only player bar view that observes
/// `PlayerService.progress`, so each playback tick re-evaluates just this lane.
struct PlayerBarTimelineLane: View {
    let seekController: PlayerBarSeekController
    /// Built by `PlayerBar`, which only re-evaluates when duration or the tracklist change.
    let segments: [PlayerBarProgressSegment]
    let accent: Color

    @Environment(PlayerService.self) private var playerService

    var body: some View {
        let duration = self.playerService.duration
        let isSeeking = self.seekController.isSeeking
        let fraction = self.seekController.displayFraction(
            progress: self.playerService.progress,
            duration: duration
        )

        PlayerBarProgressLane(
            fraction: fraction,
            accent: self.accent,
            elapsedText: isSeeking
                ? PlayerBarSeekController.formatTime(self.seekController.seekValue * duration)
                : self.seekController.formattedProgress,
            remainingText: isSeeking
                ? "-\(PlayerBarSeekController.formatTime(max(0, duration - self.seekController.seekValue * duration)))"
                : self.seekController.formattedRemaining,
            segments: self.segments,
            isLive: self.playerService.isCurrentItemLive,
            canSeek: PlayerBarSeekController.canSeek(self.playerService),
            isLoading: self.isLoading,
            onScrub: { fraction in
                self.seekController.scrub(to: fraction)
            },
            onCommit: {
                self.seekController.performSeek(playerService: self.playerService)
            }
        )
        .onChange(of: self.playerService.progress) { _, newValue in
            self.seekController.progressDidChange(newValue, duration: self.playerService.duration)
        }
        .onChange(of: self.playerService.duration) { _, newValue in
            self.seekController.durationDidChange(newValue, progress: self.playerService.progress)
        }
        // Covers playback ticks and local scrub/seek/hold transitions alike.
        .onChange(of: fraction) { _, newValue in
            self.seekController.updateCurrentSegment(fraction: newValue, segments: self.segments)
        }
        // Compares whole segments, not just IDs: boundaries move when the duration changes.
        .onChange(of: self.segments) { _, _ in
            self.updateCurrentSegment()
        }
        .onAppear {
            self.seekController.syncFromDisplayedProgress(playerService: self.playerService)
            self.updateCurrentSegment()
        }
        .onDisappear {
            // Removing the lane mid-drag (ad, error) cancels its gesture without `onCommit`.
            self.seekController.cancelScrub()
        }
    }

    private var isLoading: Bool {
        switch self.playerService.state {
        case .loading, .buffering:
            self.playerService.currentTrack != nil
        case .idle, .playing, .paused, .ended, .error:
            false
        }
    }

    private func updateCurrentSegment() {
        let fraction = self.seekController.displayFraction(
            progress: self.playerService.progress,
            duration: self.playerService.duration
        )
        self.seekController.updateCurrentSegment(fraction: fraction, segments: self.segments)
    }
}

// MARK: - PlayerBarMixTracksMenu

/// Mix-tracks menu that tracks the current segment through `PlayerBarSeekController`,
/// so it only rebuilds at segment boundaries rather than on every progress tick.
struct PlayerBarMixTracksMenu: View {
    let seekController: PlayerBarSeekController
    let segments: [PlayerBarProgressSegment]

    @Environment(PlayerService.self) private var playerService

    var body: some View {
        PlayerBarIconMenu(
            accessibilityID: AccessibilityID.PlayerBar.mixTracksButton,
            accessibilityLabel: String(localized: "Mix tracks")
        ) {
            ForEach(self.segments) { segment in
                // A toggle marks the current track with the menu's own
                // checkmark; a Label's icon is not drawn in macOS 26 menus.
                // Choosing any track, the current one included, seeks to it.
                Toggle(
                    segment.accessibilityDescription,
                    isOn: Binding(
                        get: { segment.id == self.seekController.currentSegmentID },
                        set: { _ in self.seekController.seek(to: segment, playerService: self.playerService) }
                    )
                )
                .disabled(!PlayerBarSeekController.canSeek(self.playerService))
            }
        } icon: {
            Image(systemName: "list.number")
                .font(.system(size: 16, weight: .regular))
                .frame(width: 16, height: 16)
                .foregroundStyle(.primary)
        }
    }
}
