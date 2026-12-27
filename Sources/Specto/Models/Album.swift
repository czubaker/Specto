import Foundation

// MARK: - Album

/// Represents an album from YouTube Music.
struct Album: Identifiable, Codable, Hashable {
    let id: String
    let title: String
    let artists: [Artist]?
    let thumbnailURL: URL?
    let year: String?
    let trackCount: Int?
    let libraryTargetId: String?

    init(
        id: String,
        title: String,
        artists: [Artist]?,
        thumbnailURL: URL?,
        year: String?,
        trackCount: Int?,
        libraryTargetId: String? = nil
    ) {
        self.id = id
        self.title = title
        self.artists = artists
        self.thumbnailURL = thumbnailURL
        self.year = year
        self.trackCount = trackCount
        self.libraryTargetId = libraryTargetId
    }

    /// Display string for artists (comma-separated).
    var artistsDisplay: String {
        self.artists?.map(\.name).joined(separator: ", ") ?? ""
    }

    /// Whether the album has a valid browse ID for navigation.
    /// YouTube Music album IDs start with "MPRE" (e.g., "MPREb_...").
    /// UUIDs (fallback IDs) contain hyphens and are not navigable.
    var hasNavigableId: Bool {
        // Valid YouTube Music IDs start with specific prefixes and don't contain hyphens
        !self.id.contains("-") && (self.id.hasPrefix("MPRE") || self.id.hasPrefix("OLAK"))
    }
}
