import Foundation

// MARK: - VideoVolumeCommand

/// The levels the Playback menu's Volume Up, Volume Down and Mute give the video.
enum VideoVolumeCommand {
    /// `level` moved by `step`, kept within 0...1, and rounded to hundredths so ten presses
    /// of a tenth cross the range without the sum drifting short of an end.
    static func level(_ level: Double, changedBy step: Double) -> Double {
        let moved = ((level + step) * 100).rounded() / 100
        return min(1, max(0, moved))
    }

    /// The level Unmute comes back to: the one Mute silenced, or full where the video was
    /// silent to begin with.
    static func levelAfterUnmute(before level: Double?) -> Double {
        guard let level, level > 0 else { return 1 }
        return min(1, level)
    }
}
