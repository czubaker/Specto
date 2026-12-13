import Foundation

// MARK: - YouTubePagePlayability

/// What YouTube told its watch page about a video: whether the page's player may play it, and
/// when it may not, why, in YouTube's own words.
///
/// The page's player gets this with the video, as the `playabilityStatus` of its player response.
/// A video for a channel's members, a private one, one that waits for an age check: the player
/// then shows YouTube's message and never starts, so waiting for it to start is waiting for
/// nothing.
///
/// Shape seen on a real watch page, 2026-12-04 (a members-only video, signed in):
/// `{"status": "UNPLAYABLE", "reason": "Join this channel to get access to members-only content
/// like this video, and other exclusive perks."}`.
struct YouTubePagePlayability: Equatable {
    /// YouTube's word for it: `OK`, `UNPLAYABLE`, `LOGIN_REQUIRED`, `ERROR`, `LIVE_STREAM_OFFLINE`...
    let status: String

    /// YouTube's sentence for the viewer, in the page's language.
    let reason: String?

    /// Everything but `OK` is YouTube declining, whatever its word for it.
    var isPlayable: Bool {
        self.status == "OK"
    }

    init(status: String, reason: String?) {
        self.status = status
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        // The page's text goes on screen as it is; a sentence is enough of it.
        self.reason = trimmed.isEmpty ? nil : String(trimmed.prefix(Self.longestReason))
    }

    /// Reads what `script(videoId:)` returned. Nil while the page has no answer.
    init?(pageAnswer: String?) {
        guard let pageAnswer, !pageAnswer.isEmpty,
              let data = pageAnswer.data(using: .utf8),
              let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let status = answer["status"] as? String, !status.isEmpty
        else { return nil }
        self.init(status: status, reason: answer["reason"] as? String)
    }

    private static let longestReason = 300

    /// A script for the watch page: its answer about `videoId` as JSON, or an empty string while
    /// the player has none, or still has the answer about another video.
    ///
    /// - Parameter matchesByPlayerData: whether an answer that does not name its video may be
    ///   taken for `videoId` because the player holds that video. Not so for a page that had
    ///   another video before this one: its player names the new video at once and keeps the
    ///   last one's answer until the new one arrives, and an answer without a name would then
    ///   be the last video's, taken for this one.
    static func script(videoId: String, matchesByPlayerData: Bool = true) -> String {
        """
        (function() {
            try {
                var expected = \(self.javaScriptLiteral(videoId));
                var matchesByPlayerData = \(matchesByPlayerData ? "true" : "false");
                var player = document.getElementById('movie_player');
                if (!player || typeof player.getPlayerResponse !== 'function') { return ''; }
                var response = player.getPlayerResponse();
                var playability = response && response.playabilityStatus;
                if (!playability || typeof playability.status !== 'string' || !playability.status) { return ''; }
                // A player that was given another video keeps the last one's answer until the
                // new one arrives. A refusal may come without the video's details, so the
                // player's own word for what it holds counts too, where it can be trusted.
                var details = response.videoDetails;
                var data = matchesByPlayerData && typeof player.getVideoData === 'function'
                    ? player.getVideoData()
                    : null;
                var answered = (details && details.videoId) || (data && data.video_id) || '';
                if (answered !== expected) { return ''; }
                return JSON.stringify({
                    status: playability.status,
                    reason: typeof playability.reason === 'string' ? playability.reason : ''
                });
            } catch (e) { return ''; }
        })();
        """
    }

    /// `value` as a JavaScript string literal, quotes included, so that nothing in it can end
    /// the literal early.
    private static func javaScriptLiteral(_ value: String) -> String {
        guard let data = try? JSONEncoder().encode(value), let literal = String(data: data, encoding: .utf8) else {
            return "\"\""
        }
        return literal
    }
}
