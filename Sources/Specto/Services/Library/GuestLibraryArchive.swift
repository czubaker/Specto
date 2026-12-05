import Foundation

// MARK: - GuestLibraryArchive

/// The file the Guest's library is exported to and imported from (ADR-0072):
/// its library and history, as `library.json` and `history.json` hold them,
/// in one JSON document.
struct GuestLibraryArchive: Codable, Equatable {
    /// Marks a Specto library file, so another JSON file isn't read as one.
    static let formatIdentifier = "specto.guest-library"
    static let currentVersion = 1
    static let fileExtension = "json"

    let format: String
    let version: Int
    let exportedAt: Date
    var library: GuestLibrarySnapshot
    var history: GuestHistorySnapshot

    init(library: GuestLibrarySnapshot, history: GuestHistorySnapshot, exportedAt: Date) {
        self.format = Self.formatIdentifier
        self.version = Self.currentVersion
        self.exportedAt = exportedAt
        self.library = library
        self.history = history
    }

    enum ReadError: Error, Equatable {
        /// Not JSON, or JSON without the Specto marker.
        case notALibraryFile
        /// Written by a newer Specto, whose collections this one might drop.
        case newerVersion
    }

    /// The file's bytes: sorted, indented JSON, dates in ISO 8601.
    func encoded() throws -> Data {
        let encoder = JSONEncoder.guestLibrary
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    /// Reads a library file. A file from a newer Specto, or whose library or
    /// history is of a newer version, is refused rather than read in part.
    static func decode(_ data: Data) throws -> GuestLibraryArchive {
        struct Header: Decodable {
            let format: String
            let version: Int
        }
        let decoder = JSONDecoder.guestLibrary
        guard let header = try? decoder.decode(Header.self, from: data),
              header.format == Self.formatIdentifier
        else { throw ReadError.notALibraryFile }
        guard header.version <= Self.currentVersion else { throw ReadError.newerVersion }
        let archive: GuestLibraryArchive
        do {
            archive = try decoder.decode(GuestLibraryArchive.self, from: data)
        } catch {
            throw ReadError.notALibraryFile
        }
        guard archive.library.version <= GuestLibrarySnapshot.currentVersion,
              archive.history.version <= GuestLibrarySnapshot.currentVersion
        else { throw ReadError.newerVersion }
        return archive
    }

    /// A file name such as "Specto Guest Library 2026-12-05.json".
    static func suggestedFileName(on date: Date, timeZone: TimeZone = .current) -> String {
        let day = date.formatted(Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day())
        return "Specto Guest Library \(day).\(Self.fileExtension)"
    }
}
