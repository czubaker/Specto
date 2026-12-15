import SwiftUI

// MARK: - YouTubeSponsorBlockSkipper

/// SponsorBlock on the Mac (ADR-0083): tells `SponsorBlockController` which video plays and
/// jumps over a marked part the moment the video enters it, on the watch page, in the player
/// bar and in the pop-out window alike (one player). After a skip it shows what was skipped,
/// above the player bar, with Undo.
///
/// The only view in the window that reads the player's position, so a playback tick redraws
/// just this one and nothing around it. It draws nothing until a part is skipped.
struct YouTubeSponsorBlockSkipper: View {
    @Environment(YouTubePlayerService.self) private var player
    @State private var sponsorBlock = SponsorBlockController.shared
    @State private var settings = SettingsManager.shared

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
                .allowsHitTesting(false)
            if self.settings.appSource == .video, let skip = self.sponsorBlock.lastSkip {
                YouTubeSponsorBlockSkipNotice(skip: skip) {
                    if let start = self.sponsorBlock.undoLastSkip() {
                        self.player.seek(to: start)
                    }
                }
                // Above the player bar, at its leading end.
                .padding(.leading, 24)
                .padding(.bottom, YouTubePlayerBarMetrics.barHeight + 20)
                .transition(.move(edge: .leading).combined(with: .opacity))
            }
        }
        // Undo is offered for 5 seconds after a skip, whether or not the notice could show
        // (YouTube Music on screen, the video in the pop-out): an old Undo never turns up later.
        .task(id: self.sponsorBlock.lastSkip?.id) {
            guard let id = self.sponsorBlock.lastSkip?.id else { return }
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self.sponsorBlock.clearLastSkip(id: id)
        }
        .animation(.snappy, value: self.sponsorBlock.lastSkip)
        .onChange(of: self.player.currentVideo?.videoId, initial: true) { _, videoId in
            self.sponsorBlock.videoChanged(to: videoId)
        }
        .onChange(of: self.player.progress) { _, progress in
            self.skipMarkedPart(at: progress)
        }
        .onChange(of: self.settings.sponsorBlockEnabled) { _, _ in
            self.sponsorBlock.reload()
        }
        .onChange(of: self.settings.sponsorBlockCategories) { _, _ in
            self.sponsorBlock.reload()
        }
    }

    /// Jumps over a marked part the moment the video enters it; never in an ad or a live stream,
    /// which SponsorBlock doesn't mark.
    private func skipMarkedPart(at progress: Double) {
        guard !self.player.isShowingAd,
              self.player.currentVideo?.isLive != true, !self.player.currentMediaIsLive,
              let target = self.sponsorBlock.skipTarget(
                  videoId: self.player.currentVideo?.videoId,
                  progress: progress,
                  duration: self.player.duration
              )
        else { return }
        self.player.seek(to: target)
    }
}

// MARK: - YouTubeSponsorBlockSkipNotice

/// What was just skipped, with Undo: the iPhone and iPad app's notice, on the Mac's glass.
private struct YouTubeSponsorBlockSkipNotice: View {
    let skip: SponsorBlockController.Skip
    let undo: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(self.skip.segment.category.color)
                .frame(width: 8, height: 8)
            Text(self.skip.segment.category.title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
            Button(String(localized: "Undo"), action: self.undo)
                .font(.callout.weight(.semibold))
                .buttonStyle(.plain)
                .foregroundStyle(.tint)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .compatGlass(in: .capsule)
        .accessibilityElement(children: .combine)
    }
}
