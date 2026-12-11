// MARK: - YouTubeWatchPlaybackLifecycle

@MainActor
enum YouTubeWatchPlaybackLifecycle {
    static func presentSurface(
        video: YouTubeVideo,
        player: YouTubePlayerService,
        usesCookieFreeDataStore: Bool,
        startAt: Double? = nil,
        data: WatchNextData
    ) {
        if player.currentVideo?.videoId == video.videoId {
            // Back from the pop-out window or the player bar.
            if player.surfaceLocation == .floating || player.surfaceLocation == .playerBar {
                player.dockInline()
            }
            // Its page was freed while music played (ADR-0074): show it
            // again, paused where it was.
            player.restoreUnloadedPageForDisplay()
        } else {
            player.play(
                video: video,
                usesCookieFreeDataStore: usesCookieFreeDataStore,
                startAt: startAt
            )
        }
        player.setUpNext(data.related)
        player.setChapters(data.chapters)
        player.heatmap = data.heatmap
        player.activeInlineVideoId = video.videoId
    }

    static func synchronizeLoadedData(
        videoId: String,
        player: YouTubePlayerService,
        data: WatchNextData
    ) {
        guard player.currentVideo?.videoId == videoId else { return }
        player.adoptLoadedTitle(data.videoTitle, videoId: videoId)
        player.setUpNext(data.related)
        player.setChapters(data.chapters)
        player.heatmap = data.heatmap
        player.setCurrentDetails(YouTubeWatchDetails(
            channel: data.channel,
            viewCountText: data.viewCountText,
            publishedText: data.publishedText
        ))
    }
}
