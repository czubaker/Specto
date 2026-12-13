import Foundation

// MARK: - YouTubePageVideoState

/// What the watch page's video is doing, as the page itself says when asked.
///
/// The player service hears of a pause from the page's reports, and while the app leaves the
/// screen a report can be more than a second late (seen on an iPhone, 2026-12-04: the page's
/// video was paused at 23:51:38.5, and the report came at 23:51:39.8). What has to be decided in
/// that second is asked of the page directly.
enum YouTubePageVideoState: String, Equatable, Sendable {
    /// Playing, or about to: it may be waiting for data.
    case playing

    /// Paused, and neither by Specto nor at its end. When the viewer had it playing and has not
    /// touched it since, that was WebKit, which pauses a page's video as its app leaves the
    /// screen.
    case pausedFromOutside = "paused"

    /// Nothing to go on with: no video, one that has ended, or one Specto paused for the viewer.
    case stopped

    /// Reads what `script` returned. A page that gives no answer has nothing to go on with.
    init(pageAnswer: String?) {
        self = pageAnswer.flatMap(Self.init(rawValue:)) ?? .stopped
    }

    /// Asks the page. `__spectoNativePausePending` is what the web player's own `pause()` leaves
    /// set and its `play()` clears (`YouTubeWatchWebView`): the mark of a pause the viewer asked
    /// Specto for.
    static let script = """
    (function() {
        var video = document.querySelector('#movie_player video') || document.querySelector('video');
        if (!video || video.ended) { return 'stopped'; }
        if (!video.paused) { return 'playing'; }
        return window.__spectoNativePausePending === true ? 'stopped' : 'paused';
    })();
    """
}
