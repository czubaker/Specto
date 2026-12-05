import Foundation

// MARK: - TakeoutCSV

/// Reads the CSV files in a Google Takeout export (RFC 4180): fields
/// separated by commas, quoted when they hold a comma, quote, or line break,
/// with a doubled quote for a quote. A byte order mark at the start is skipped.
enum TakeoutCSV {
    static func rows(in data: Data) -> [[String]] {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else {
            return []
        }
        return self.rows(in: text)
    }

    static func rows(in text: String) -> [[String]] {
        var rows: [[String]] = []
        var row: [String] = []
        var field = ""
        var isQuoted = false
        var fieldWasQuoted = false
        // Stop is checked now and then; the caller throws a cut-short file away.
        var isStopped = false
        var characters = text.unicodeScalars.makeIterator()
        var pending = characters.next()
        if pending == "\u{FEFF}" {
            pending = characters.next()
        }

        func endField() {
            row.append(fieldWasQuoted ? field : field.trimmingCharacters(in: .whitespaces))
            field = ""
            fieldWasQuoted = false
        }

        func endRow() {
            endField()
            // A blank line separates sections in older exports; it isn't a row.
            if !(row.count == 1 && row[0].isEmpty) {
                rows.append(row)
                if rows.count.isMultiple(of: 1024), Task.isCancelled {
                    isStopped = true
                }
            }
            row = []
        }

        while !isStopped, let scalar = pending {
            pending = characters.next()
            if isQuoted {
                if scalar == "\"" {
                    if pending == "\"" {
                        field.unicodeScalars.append("\"")
                        pending = characters.next()
                    } else {
                        isQuoted = false
                    }
                } else {
                    field.unicodeScalars.append(scalar)
                }
                continue
            }
            switch scalar {
            case "\"" where field.isEmpty:
                isQuoted = true
                fieldWasQuoted = true
            case ",":
                endField()
            case "\r":
                if pending == "\n" {
                    pending = characters.next()
                }
                endRow()
            case "\n":
                endRow()
            default:
                field.unicodeScalars.append(scalar)
            }
        }
        if !field.isEmpty || fieldWasQuoted || !row.isEmpty {
            endRow()
        }
        return rows
    }
}
