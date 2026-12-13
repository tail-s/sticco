import AppKit

/// Reads the notes of Apple's Stickies: since macOS 10.15 one `<id>.rtfd` package per note in its container.
/// Only the text and dates come over; Stickies keeps colors and positions in a separate file that isn't read.
enum StickiesImport {
    static var folder: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Containers/com.apple.Stickies/Data/Library/Stickies", isDirectory: true)
    }

    /// The .rtfd packages among `urls`: packages themselves, or the ones directly inside a folder.
    /// Throws when a folder can't be listed (missing, or another app's container the user hasn't allowed).
    static func packages(in urls: [URL]) throws -> [URL] {
        var found: [URL] = []
        for url in urls {
            if url.pathExtension.lowercased() == "rtfd" {
                found.append(url)
            } else {
                let items = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
                found += items.filter { $0.pathExtension.lowercased() == "rtfd" }
            }
        }
        return found.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The notes from `packages`, newest edit first, and how many couldn't be read. Empty notes are skipped.
    static func read(_ packages: [URL], stageID: String) -> (notes: [Note], failed: Int) {
        var notes: [Note] = []
        var failed = 0
        for url in packages {
            guard let text = try? NSAttributedString(url: url, options: [.documentType: NSAttributedString.DocumentType.rtfd],
                                                     documentAttributes: nil) else {
                failed += 1
                continue
            }
            guard let (title, body) = split(plainText(text)) else { continue }
            let dates = try? url.resourceValues(forKeys: [.creationDateKey, .contentModificationDateKey])
            var note = Note()
            note.title = title
            note.body = body
            note.stageID = stageID
            note.color = .yellow
            note.isOpen = false
            note.createdAt = dates?.creationDate ?? Date()
            note.updatedAt = dates?.contentModificationDate ?? note.createdAt
            notes.append(note)
        }
        return (notes.sorted { $0.updatedAt > $1.updatedAt }, failed)
    }

    /// The text with Stickies' lists written out. A list keeps its items in paragraph styles, with no marker in the text
    /// (older systems put one there; it is dropped so it isn't written twice), so each item gets Sticco's own:
    /// "- " for bullets or the list's number, indented two spaces per level.
    static func plainText(_ text: NSAttributedString) -> String {
        let string = text.string as NSString
        var lines: [String] = []
        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byParagraphs) { line, range, _, _ in
            var line = line ?? ""
            if range.length > 0, let style = text.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
               let list = style.textLists.last {
                let marker = list.marker(forItemNumber: text.itemNumber(in: list, at: range.location))
                let afterTabs = line.drop { $0 == "\t" }
                if afterTabs.hasPrefix(marker + "\t") { line = String(afterTabs.dropFirst(marker.count + 1)) }
                line = String(repeating: "  ", count: style.textLists.count - 1) + (list.isOrdered ? marker + " " : "- ") + line
            }
            lines.append(line)
        }
        return lines.joined(separator: "\n")
    }

    /// Bullets Stickies writes as text at the start of a line, after a tab per nesting level.
    static let listMarkers = ["•\t", "◦\t", "▪\t", "⁃\t", "–\t", "-\t"]

    /// Line breaks become "\n" and Stickies' bullets Sticco's "- ", nested two spaces per tab. Images and other
    /// attachments (U+FFFC in the text) are left out, so a note with only an image counts as empty.
    static func normalize(_ text: String) -> String {
        let unified = text.replacingOccurrences(of: "\u{FFFC}", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .replacingOccurrences(of: "\u{2028}", with: "\n")
            .replacingOccurrences(of: "\u{2029}", with: "\n")
        return unified.components(separatedBy: "\n").map { line in
            let tabs = line.prefix { $0 == "\t" }
            let rest = line.dropFirst(tabs.count)
            guard let marker = listMarkers.first(where: { rest.hasPrefix($0) }) else { return line }
            return String(repeating: "  ", count: tabs.count) + "- " + rest.dropFirst(marker.count)
        }.joined(separator: "\n")
    }

    /// Title = the first non-empty line, body = the rest without leading blank lines or trailing whitespace.
    /// nil for a note with nothing in it.
    static func split(_ text: String) -> (title: String, body: String)? {
        let lines = normalize(text).components(separatedBy: "\n")
        let blank: (String) -> Bool = { $0.trimmingCharacters(in: .whitespaces).isEmpty }
        guard let first = lines.firstIndex(where: { !blank($0) }) else { return nil }
        let title = lines[first].trimmingCharacters(in: .whitespaces)
        var body = lines[(first + 1)...].drop(while: blank).joined(separator: "\n")
        while let last = body.last, last.isWhitespace { body.removeLast() }
        return (title, body)
    }
}
