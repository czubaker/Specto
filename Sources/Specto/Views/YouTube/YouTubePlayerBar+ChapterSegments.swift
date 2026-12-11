import Foundation

// MARK: - ChapterProgressSpan

/// A chapter's span on the timeline, in seconds.
private struct ChapterProgressSpan {
    let chapter: YouTubeChapter
    let start: TimeInterval
    let end: TimeInterval
}

extension YouTubePlayerBar {
    /// Converts YouTube's chapter starts and optional bounds into the same normalized spans used by
    /// the music player's segmented mix seek bar. Marker data remains separate so chapter snapping
    /// and the existing metadata preview continue to work while segment visuals are active.
    static func chapterProgressSegments(
        chapters: [YouTubeChapter],
        duration: TimeInterval
    ) -> [PlayerBarProgressSegment] {
        guard duration.isFinite, duration > 0 else { return [] }

        let sortedChapters = chapters
            .filter { chapter in
                chapter.startTime.isFinite
                    && chapter.startTime >= 0
                    && chapter.startTime < duration
            }
            .sorted { lhs, rhs in
                if lhs.startTime != rhs.startTime {
                    return lhs.startTime < rhs.startTime
                }
                return lhs.title < rhs.title
            }

        var uniqueChapters: [YouTubeChapter] = []
        for chapter in sortedChapters where uniqueChapters.last?.startTime != chapter.startTime {
            uniqueChapters.append(chapter)
        }

        let resolvedChapters: [ChapterProgressSpan] = uniqueChapters.enumerated().compactMap { index, chapter in
            let start = chapter.startTime
            let nextStart = uniqueChapters.indices.contains(index + 1)
                ? uniqueChapters[index + 1].startTime
                : duration
            let upperBound = min(nextStart, duration)
            let explicitEnd = chapter.endTime.flatMap { endTime in
                endTime.isFinite && endTime > start ? endTime : nil
            }
            let end = min(explicitEnd ?? upperBound, upperBound)
            guard end > start else { return nil }
            return ChapterProgressSpan(chapter: chapter, start: start, end: end)
        }

        let count = resolvedChapters.count
        return resolvedChapters.enumerated().map { index, resolved in
            PlayerBarProgressSegment(
                id: resolved.chapter.id,
                start: resolved.start / duration,
                end: resolved.end / duration,
                index: index,
                count: count,
                title: resolved.chapter.title,
                itemLabel: String(localized: "Chapter"),
                rangeText: "\(Self.formatTime(resolved.start)) – \(Self.formatTime(resolved.end))"
            )
        }
    }

    /// "m:ss", or "h:mm:ss" past an hour.
    static func formatTime(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0:00" }
        let total = Int(seconds)
        let hours = total / 3600
        let mins = (total % 3600) / 60
        let secs = total % 60
        if hours > 0 {
            return String(format: "%d:%02d:%02d", hours, mins, secs)
        }
        return String(format: "%d:%02d", mins, secs)
    }
}
