import Foundation

/// A dated copy of the notes file for each day Sticco is used, so a bad day can be undone.
enum Backups {
    /// Daily copies kept; older ones are removed.
    static let keep = 14
    /// Copies made just before a restore, kept separately so restoring twice can't push out the dailies.
    static let keepAside = 5

    private static func stamp(_ date: Date, _ format: String) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = format
        return f.string(from: date)
    }

    static func dailyName(for date: Date) -> String { "notes-\(stamp(date, "yyyy-MM-dd")).json" }

    /// Copies `file` once per calendar day, before that day's first save overwrites it. Returns the copy it made, if any.
    @discardableResult
    static func backUpIfNeeded(_ file: URL, in directory: URL, now: Date = Date()) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return nil }
        let copy = directory.appendingPathComponent(dailyName(for: now))
        guard !fm.fileExists(atPath: copy.path) else { return nil }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: copy)
        } catch {
            return nil
        }
        // A copy keeps the original's dates; stamp it, so "last backup" means when it was made.
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: copy.path)
        prune(in: directory)
        return copy
    }

    /// Keeps the file as it is right now, before a restore replaces it.
    @discardableResult
    static func copyAside(_ file: URL, in directory: URL, now: Date = Date()) -> URL? {
        let fm = FileManager.default
        guard fm.fileExists(atPath: file.path) else { return nil }
        let time = stamp(now, "yyyy-MM-dd-HHmmss")
        var copy = directory.appendingPathComponent("notes-\(time)-before-restore.json")
        var n = 2
        while fm.fileExists(atPath: copy.path) {
            copy = directory.appendingPathComponent("notes-\(time)-\(n)-before-restore.json")
            n += 1
        }
        do {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
            try fm.copyItem(at: file, to: copy)
        } catch {
            return nil
        }
        try? fm.setAttributes([.modificationDate: now], ofItemAtPath: copy.path)
        prune(in: directory)
        return copy
    }

    /// Every backup in the folder, newest name first.
    static func list(in directory: URL) -> [URL] {
        let files = (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        return files.filter { isDaily($0) || isAside($0) }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    static func prune(in directory: URL) {
        let all = list(in: directory)
        for old in all.filter(isDaily).dropFirst(keep) + all.filter(isAside).dropFirst(keepAside) {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// "notes-2026-12-06.json"
    private static func isDaily(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        guard name.hasPrefix("notes-"), name.hasSuffix(".json"), name.utf8.count == 21 else { return false }
        // Only a real date counts, so a file of the user's own in this folder is never pruned.
        return zip(name.dropFirst(6).prefix(10), "dddd-dd-dd").allSatisfy { c, p in p == "d" ? (c.isASCII && c.isNumber) : c == "-" }
    }
    /// "notes-2026-12-06-153000-before-restore.json"
    private static func isAside(_ url: URL) -> Bool {
        let name = url.lastPathComponent
        return name.hasPrefix("notes-") && name.hasSuffix("-before-restore.json")
    }
}
