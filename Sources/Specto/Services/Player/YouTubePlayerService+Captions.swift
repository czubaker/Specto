import Foundation

// MARK: - Caption State

extension YouTubePlayerService {
    /// Keeps the captions menu in step with the page. YouTube can turn captions
    /// on after the menu first read them (a saved "always show captions"
    /// preference, or a video's default) and the C key toggles them, so each
    /// state update reports the track on screen.
    ///
    /// - Parameters:
    ///   - reportedTrack: The track's code, empty while captions are off, or
    ///     nil when the player can't say yet (left as it is).
    ///   - now: The current time, for the hold after a menu pick.
    func syncCaptionState(reportedTrack: String?, now: Date = Date()) {
        guard let reportedTrack else { return }
        if let heldUntil = self.captionSelectionHeldUntil {
            guard now >= heldUntil else { return }
            self.captionSelectionHeldUntil = nil
        }
        let code = reportedTrack.isEmpty ? nil : reportedTrack
        if self.activeCaptionLanguageCode != code {
            self.activeCaptionLanguageCode = code
        }
    }
}
