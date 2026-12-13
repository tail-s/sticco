import Foundation
import Combine

/// Owns notes and stages, persisted as one JSON file in Application Support.
@MainActor
final class NoteStore: ObservableObject {
    static let shared = NoteStore()

    @Published private(set) var notes: [Note] = []
    @Published private(set) var stages: [Stage] = Stage.defaults
    /// Recently Deleted: notes kept for `trashDays` after deleting, newest first.
    @Published private(set) var trash: [Note] = []
    /// True while the last attempt to write the notes file failed; the changes are only in memory then.
    @Published private(set) var saveFailed = false

    nonisolated static let trashDays = 30

    /// Bump when the file format changes in a way older versions must not overwrite.
    nonisolated static let fileVersion = 1

    private struct Snapshot: Encodable {
        var version = NoteStore.fileVersion
        var notes: [Note]
        var stages: [Stage]
        var trash: [Note]
    }

    private struct RawSnapshot: Decodable {
        var version: Int?
        var notes: [Lossy<Note>]?
        var stages: [Lossy<Stage>]?
        var trash: [Lossy<Note>]?
    }

    struct DecodedFile {
        var version: Int
        var notes: [Note]
        var stages: [Stage]
        var trash: [Note] = []
    }

    enum LoadProblem {
        /// The file couldn't be read; a copy was kept at this URL and saving is off.
        case unreadable(URL)
        /// Written by a newer Sticco; saving is off so its extra data isn't lost.
        case newerVersion
    }

    @Published private(set) var loadProblem: LoadProblem?

    nonisolated static var supportDirectory: URL {
        // STICCO_DATA_DIR points a development run at a scratch folder instead of the real notes.
        if let custom = ProcessInfo.processInfo.environment["STICCO_DATA_DIR"], !custom.isEmpty {
            let dir = URL(fileURLWithPath: custom, isDirectory: true)
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            return dir
        }
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("Sticco", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private let directory: URL
    private var fileURL: URL { directory.appendingPathComponent("notes.json") }
    var backupsDirectory: URL { directory.appendingPathComponent("Backups", isDirectory: true) }
    private var saveWork: DispatchWorkItem?
    var readOnly = false

    func replaceAll(_ new: [Note]) { notes = new }

    private init() {
        directory = Self.supportDirectory
        load()
    }

    /// A store on another folder, for tests.
    init(directory: URL) {
        self.directory = directory
        load()
    }

    // MARK: Notes

    func note(_ id: UUID) -> Note? { notes.first { $0.id == id } }

    @discardableResult
    func createNote(stageID: String? = nil, color: NoteColor = .yellow) -> Note {
        var note = Note()
        note.stageID = stageID ?? stages.first?.id ?? "todo"
        note.color = color
        notes.insert(note, at: 0)
        scheduleSave()
        return note
    }

    /// Adds notes made elsewhere (an import) in one go, so they cost one save. They go to the top, in the order given.
    func importNotes(_ new: [Note]) {
        guard !new.isEmpty else { return }
        notes.insert(contentsOf: new, at: 0)
        scheduleSave()
    }

    func update(_ id: UUID, _ mutate: (inout Note) -> Void) {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { return }
        var copy = notes[i]
        mutate(&copy)
        guard copy != notes[i] else { return }
        if copy.title != notes[i].title || copy.body != notes[i].body || copy.stageID != notes[i].stageID {
            copy.updatedAt = Date()
        }
        notes[i] = copy
        scheduleSave()
    }

    /// Notes closed without any content don't pile up in the dashboard.
    func deleteIfEmpty(_ id: UUID) {
        guard let n = note(id), !n.alarm.isOn,
              n.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              n.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        notes.removeAll { $0.id == id }
        scheduleSave()
    }

    // MARK: Recently Deleted

    /// Deleting keeps the note for `trashDays`. Its sticky closes and its alarm stops, because it leaves `notes`.
    func moveToTrash(_ id: UUID) { moveToTrash([id]) }

    /// Several at once (the dashboard's multi-selection), so their stickies close together.
    func moveToTrash(_ ids: [UUID]) {
        let wanted = Set(ids)
        let now = Date()
        let moved = notes.filter { wanted.contains($0.id) }.map { note -> Note in
            var note = note
            note.deletedAt = now
            note.isOpen = false
            return note
        }
        guard !moved.isEmpty else { return }
        notes.removeAll { wanted.contains($0.id) }
        trash.insert(contentsOf: moved, at: 0)
        scheduleSave()
    }

    /// `reopen` puts the sticky back on the desktop, for undoing a delete that closed it.
    func restore(_ id: UUID, reopen: Bool = false) { restore([id], reopen: reopen ? [id] : []) }

    /// Several at once; the ones in `reopen` go back on the desktop.
    func restore(_ ids: [UUID], reopen: Set<UUID> = []) {
        let wanted = Set(ids)
        let back = trash.filter { wanted.contains($0.id) }.map { note -> Note in
            var note = note
            note.deletedAt = nil
            if reopen.contains(note.id) { note.isOpen = true }
            // Its stage may have been removed while it was away.
            if !stages.contains(where: { $0.id == note.stageID }) { note.stageID = stages.first?.id ?? "todo" }
            return note
        }
        guard !back.isEmpty else { return }
        trash.removeAll { wanted.contains($0.id) }
        notes.insert(contentsOf: back, at: 0)
        scheduleSave()
    }

    func deletePermanently(_ id: UUID) {
        trash.removeAll { $0.id == id }
        scheduleSave()
    }

    func emptyTrash() {
        guard !trash.isEmpty else { return }
        trash.removeAll()
        scheduleSave()
    }

    /// Drops notes that have been in Recently Deleted longer than `trashDays`.
    func purgeTrash(now: Date = Date()) {
        let cutoff = now.addingTimeInterval(-Double(Self.trashDays) * 86_400)
        let kept = trash.filter { ($0.deletedAt ?? now) > cutoff }
        guard kept.count != trash.count else { return }
        trash = kept
        scheduleSave()
    }

    func toggleCheck(_ id: UUID, line: Int) {
        update(id) { $0.body = NoteLine.toggleCheck(at: line, in: $0.body) }
    }

    /// Every alarm switch goes through here so a stale one-off date is refreshed when it is turned on.
    func setAlarm(_ id: UUID, on: Bool) {
        update(id) { $0.alarm.setOn(on) }
    }

    /// An alarm's "Mark as Done": the note moves to the done stage, and a one-off alarm has done its job.
    func markDone(_ id: UUID) {
        let done = stages.last { $0.tone == .done } ?? stages.last
        update(id) {
            if let done { $0.stageID = done.id }
            if $0.alarm.repeatRule == .never { $0.alarm.isOn = false }
        }
    }

    func setAlarmRepeat(_ id: UUID, _ rule: RepeatRule) {
        update(id) { $0.alarm.setRepeat(rule) }
    }

    func cycleStage(_ id: UUID) {
        guard let note = note(id) else { return }
        let ids = stages.map(\.id)
        let next = ids.firstIndex(of: note.stageID).map { ids[($0 + 1) % ids.count] } ?? ids.first ?? "todo"
        update(id) { $0.stageID = next }
    }

    // MARK: Stages

    func stage(_ id: String) -> Stage { stages.first { $0.id == id } ?? stages.first ?? Stage.defaults[0] }

    func setStages(_ new: [Stage]) {
        guard !new.isEmpty else { return }
        stages = new
        let valid = Set(new.map(\.id))
        for i in notes.indices where !valid.contains(notes[i].stageID) { notes[i].stageID = new[0].id }
        scheduleSave()
    }

    // MARK: Persistence

    nonisolated static func decodeFile(_ data: Data) throws -> DecodedFile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let raw = try decoder.decode(RawSnapshot.self, from: data)
        guard let notes = raw.notes else { throw CocoaError(.fileReadCorruptFile) }
        // A hand-merged file can repeat an id; the second note gets a new one rather than being dropped.
        var seen = Set<UUID>()
        func unique(_ list: [Note]) -> [Note] {
            list.map { note in
                var note = note
                if !seen.insert(note.id).inserted { note.id = UUID(); seen.insert(note.id) }
                return note
            }
        }
        let live = unique(notes.compactMap(\.value))
        return DecodedFile(version: raw.version ?? 1, notes: live, stages: (raw.stages ?? []).compactMap(\.value),
                           trash: unique((raw.trash ?? []).compactMap(\.value)))
    }

    /// Never starts from an empty list when a file exists but can't be read: that empty list would overwrite it.
    private func load() {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            notes = Self.welcomeNotes()
            return
        }
        do {
            let file = try Self.decodeFile(Data(contentsOf: fileURL))
            notes = file.notes
            stages = file.stages.isEmpty ? Stage.defaults : file.stages
            trash = file.trash
            if file.version > Self.fileVersion {
                readOnly = true
                loadProblem = .newerVersion
            } else {
                purgeTrash()
            }
        } catch {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let copy = directory.appendingPathComponent("notes.unreadable-\(stamp).json")
            try? FileManager.default.copyItem(at: fileURL, to: copy)
            readOnly = true
            loadProblem = .unreadable(copy)
        }
    }

    func scheduleSave() {
        saveWork?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.saveNow() }
        saveWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: work)
    }

    func saveNow() {
        guard !readOnly else { return }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(Snapshot(notes: notes, stages: stages, trash: trash)) else { return }
        // The folder may have been removed while Sticco was running.
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        // Yesterday's file is set aside before today's first save replaces it.
        Backups.backUpIfNeeded(fileURL, in: backupsDirectory)
        do {
            try data.write(to: fileURL, options: .atomic)
            if saveFailed { saveFailed = false }
        } catch {
            if !saveFailed { saveFailed = true }
            // Keep trying: until a save goes through, the changes exist only in memory.
            saveWork?.cancel()
            let work = DispatchWorkItem { [weak self] in self?.saveNow() }
            saveWork = work
            DispatchQueue.main.asyncAfter(deadline: .now() + 15, execute: work)
        }
    }

    // MARK: Backups

    var lastBackupDate: Date? {
        Backups.list(in: backupsDirectory).compactMap { try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate }.max()
    }

    /// Replaces everything with a backup (or any Sticco notes file). The current file is copied aside first,
    /// and saving resumes even if the store was read-only because its own file couldn't be read.
    func restoreBackup(from url: URL) throws {
        let file = try Self.decodeFile(Data(contentsOf: url))
        guard file.version <= Self.fileVersion else { throw CocoaError(.fileReadUnknown) }
        saveNow()
        // The promised copy of the current notes comes first: nothing is replaced without it.
        guard readOnly || !saveFailed else { throw CocoaError(.fileWriteUnknown) }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            guard Backups.copyAside(fileURL, in: backupsDirectory) != nil else { throw CocoaError(.fileWriteUnknown) }
        }
        notes = file.notes
        stages = file.stages.isEmpty ? Stage.defaults : file.stages
        trash = file.trash
        readOnly = false
        loadProblem = nil
        saveNow()
    }

    private static func welcomeNotes() -> [Note] {
        var a = Note()
        a.title = "Welcome to Sticco"
        a.body = "[x] Open your first sticky\n[ ] Type [ ] for a checkbox\n[ ] Type - for a bullet\n- Click the stage label to move it along\nSet an alarm from the bell below."
        a.stageID = "doing"
        a.color = .yellow
        a.frame = CodableRect(CGRect(x: 160, y: 420, width: 300, height: 320))
        return [a]
    }
}
