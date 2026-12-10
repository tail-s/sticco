import Foundation

/// What Return does in a note's body: continue the checklist or bullet list the cursor is in, or end it on an empty item.
/// Positions are UTF-16 offsets, as AppKit's text views count them.
enum ListContinuation {
    struct Edit: Equatable {
        var range: NSRange
        var replacement: String
    }

    /// The edit to make instead of a plain line break when Return is pressed with the cursor at `location`,
    /// or nil when the text view should insert its ordinary line break.
    static func edit(in text: String, at location: Int) -> Edit? {
        let ns = text as NSString
        guard location >= 0, location <= ns.length else { return nil }
        // The cursor's line, split at "\n" only as `NoteLine.parse` does; a "\r" before the "\n" belongs to the line break.
        var start = location, end = location
        while start > 0, ns.character(at: start - 1) != 0x0A { start -= 1 }
        while end < ns.length, ns.character(at: end) != 0x0A { end += 1 }
        if end > location, ns.character(at: end - 1) == 0x0D { end -= 1 }
        let raw = ns.substring(with: NSRange(location: start, length: end - start))
        guard let marker = marker(of: raw) else { return nil }
        // Return before or inside the marker is an ordinary line break.
        guard location - start >= marker.length else { return nil }
        let content = (raw as NSString).substring(from: marker.length)
        if content.trimmingCharacters(in: .whitespaces).isEmpty {
            // Return on an empty item ends the list: the marker goes, the (now empty) line stays.
            return Edit(range: NSRange(location: start, length: end - start), replacement: "")
        }
        return Edit(range: NSRange(location: location, length: 0), replacement: "\n" + marker.next)
    }

    /// The list marker a line starts with, by the same rules as `NoteLine.parse`: its length including the indent,
    /// and what the next line should start with (a ticked box continues as an empty one).
    private static func marker(of line: String) -> (length: Int, next: String)? {
        let units = Array(line.utf16)
        var i = 0
        while i < units.count, units[i] == 0x20 || units[i] == 0x09 { i += 1 }
        let indent = String(decoding: units[..<i], as: UTF16.self)
        if i < units.count, units[i] == 0x5B {   // "[ ]", "[x]", "[X]" or "[]"
            var j = i + 1
            if j < units.count, units[j] == 0x20 || units[j] == 0x78 || units[j] == 0x58 { j += 1 }
            if j < units.count, units[j] == 0x5D {
                j += 1
                while j < units.count, units[j] == 0x20 { j += 1 }
                return (j, indent + "[ ] ")
            }
        }
        for bullet in ["- ", "• ", "* "] where units[i...].starts(with: bullet.utf16) {
            return (i + bullet.utf16.count, indent + bullet)
        }
        return nil
    }
}
