import Foundation

// The YouTube Music address of each kind of item, or nil when it has none.

extension Song {
    var shareURL: URL? {
        guard let encodedId = self.videoId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) else {
            return nil
        }
        return URL(string: "https://music.youtube.com/watch?v=\(encodedId)")
    }
}

extension Playlist {
    var shareURL: URL? {
        // A Guest's playlist lives only on this Mac, so it has no link (ADR-0069).
        guard !GuestPlaylistID.isLocal(self.id),
              let encodedId = self.id.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed)
        else {
            return nil
        }
        return URL(string: "https://music.youtube.com/playlist?list=\(encodedId)")
    }
}

extension Album {
    var shareURL: URL? {
        // Only albums with navigable IDs (MPRE or OLAK prefixes) can be shared
        guard self.hasNavigableId else { return nil }
        guard let encodedId = self.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://music.youtube.com/browse/\(encodedId)")
    }
}

extension Artist {
    var shareURL: URL? {
        guard let publicChannelId = self.publicChannelId,
              let encodedId = publicChannelId.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)
        else {
            return nil
        }

        return URL(string: "https://music.youtube.com/channel/\(encodedId)")
    }
}

extension PodcastShow {
    var shareURL: URL? {
        // Podcast show IDs start with "MPSPP" prefix
        guard self.hasNavigableId else { return nil }
        guard let encodedId = self.id.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) else {
            return nil
        }
        return URL(string: "https://music.youtube.com/browse/\(encodedId)")
    }
}
