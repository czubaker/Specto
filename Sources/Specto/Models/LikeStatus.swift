import Foundation

// MARK: - LikeStatus

/// Represents the like/dislike status of a song in YouTube Music.
enum LikeStatus: String, Codable, Equatable {
    /// Song is liked (thumbs up).
    case like = "LIKE"

    /// Song is disliked (thumbs down).
    case dislike = "DISLIKE"

    /// Song has no rating (neutral).
    case indifferent = "INDIFFERENT"
}

// MARK: - FeedbackTokens

/// Tokens used for library add/remove operations.
/// These are obtained from song metadata in API responses.
struct FeedbackTokens: Codable, Hashable {
    /// Token to add the song to library.
    let add: String?

    /// Token to remove the song from library.
    let remove: String?
}
