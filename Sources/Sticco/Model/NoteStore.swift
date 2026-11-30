import Foundation
import Combine

/// Owns notes and stages, persisted as one JSON file in Application Support.
@MainActor
final class NoteStore: ObservableObject {
    static let shared = NoteStore()

    @Published private(set) var notes: [Note] = []
    @Published private(set) var stages: [Stage] = Stage.defaults

    /// Bump when the file format changes in a way older versions must not overwrite.
    nonisolated static let fileVersion = 1

    private struct Snapshot: Encodable {
        var version = NoteStore.fileVersion
        var notes: [Note]
        var stages: [Stage]
    }

    private struct RawSnapshot: Decodable {
        var version: Int?
        var notes: [Lossy<Note>]?
        var stages: [Lossy<Stage>]?
    }

    struct DecodedFile {
        var version: Int
        var notes: [Note]
        var stages: [Stage]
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

    private var fileURL: URL { Self.supportDirectory.appendingPathComponent("notes.json") }
    private var saveWork: DispatchWorkItem?
    var readOnly = false

    func replaceAll(_ new: [Note]) { notes = new }

    private init() { load() }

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
        delete(id)
    }

    func delete(_ id: UUID) {
        notes.removeAll { $0.id == id }
        scheduleSave()
    }

    func toggleCheck(_ id: UUID, line: Int) {
        update(id) { $0.body = NoteLine.toggleCheck(at: line, in: $0.body) }
    }

    /// Every alarm switch goes through here so a stale one-off date is refreshed when it is turned on.
    func setAlarm(_ id: UUID, on: Bool) {
        update(id) { $0.alarm.setOn(on) }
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
        return DecodedFile(version: raw.version ?? 1, notes: notes.compactMap(\.value), stages: (raw.stages ?? []).compactMap(\.value))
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
            if file.version > Self.fileVersion {
                readOnly = true
                loadProblem = .newerVersion
            }
        } catch {
            let stamp = ISO8601DateFormatter().string(from: Date()).replacingOccurrences(of: ":", with: "-")
            let copy = Self.supportDirectory.appendingPathComponent("notes.unreadable-\(stamp).json")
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
        guard let data = try? encoder.encode(Snapshot(notes: notes, stages: stages)) else { return }
        try? data.write(to: fileURL, options: .atomic)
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
