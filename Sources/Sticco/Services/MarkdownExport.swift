import Foundation

/// Writes notes as plain Markdown files, one per note, so they can move to any other app.
enum MarkdownExport {
    /// `[ ]` lines become task-list items, `- ` lines bullets; plain lines keep their line breaks.
    static func markdown(for note: Note, title: String, stage: String) -> String {
        var out = ["# \(title)", "", "_\(stage)_", ""]
        var previous: NoteLine.Kind?
        for line in note.lines {
            let text = line.text
            let isList = line.kind != .text
            if case .text = line.kind, text.trimmingCharacters(in: .whitespaces).isEmpty {
                if out.last != "" { out.append("") }
                previous = nil
                continue
            }
            // A list and a paragraph need a blank line between them to render as two things.
            if let p = previous, (p != .text) != isList, out.last != "" { out.append("") }
            switch line.kind {
            case .check(let done): out.append("- [\(done ? "x" : " ")] \(text)")
            case .bullet: out.append("- \(text)")
            case .text:
                // Two trailing spaces keep the line break between consecutive plain lines.
                if previous == .text, let last = out.indices.last, out[last] != "" { out[last] += "  " }
                out.append(text)
            }
            previous = line.kind
        }
        while out.last == "" { out.removeLast() }
        return out.joined(separator: "\n") + "\n"
    }

    /// A file name that is safe in Finder and unique within one export.
    static func fileName(for title: String, taken: inout Set<String>) -> String {
        let illegal = CharacterSet(charactersIn: "/:\\").union(.controlCharacters).union(.newlines)
        var base = String(title.unicodeScalars.map { illegal.contains($0) ? "-" : Character($0) })
            .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        if base.count > 80 { base = String(base.prefix(80)).trimmingCharacters(in: .whitespaces) }
        // The file system counts 255 UTF-16 units of the decomposed name, so emoji and Hangul weigh more than one.
        while base.decomposedStringWithCanonicalMapping.utf16.count > 200 { base.removeLast() }
        base = base.trimmingCharacters(in: .whitespaces)
        if base.isEmpty { base = "Note" }
        var name = base
        var n = 2
        while taken.contains(name.lowercased()) {
            name = "\(base) \(n)"
            n += 1
        }
        taken.insert(name.lowercased())
        return name + ".md"
    }

    /// Returns the number of files written.
    @discardableResult
    static func export(_ notes: [Note], to folder: URL, untitled: String, stageName: (Note) -> String) throws -> Int {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var taken = Set<String>()
        for note in notes {
            let title = note.title.trimmingCharacters(in: .whitespaces).isEmpty ? untitled : note.title
            var file = folder.appendingPathComponent(fileName(for: title, taken: &taken))
            // The disk folds case and accents differently from Swift; never land on a file that is already there.
            while FileManager.default.fileExists(atPath: file.path) {
                file = folder.appendingPathComponent(fileName(for: title, taken: &taken))
            }
            try markdown(for: note, title: title, stage: stageName(note)).write(to: file, atomically: true, encoding: .utf8)
        }
        return notes.count
    }
}
