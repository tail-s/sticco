import AppKit
import SwiftUI
import XCTest
@testable import Sticco

final class NoteLineTests: XCTestCase {
    func testParsesAllLineKinds() {
        let lines = NoteLine.parse("[ ] a\n[x] b\n[] c\n- d\n• e\nplain")
        XCTAssertEqual(lines.map(\.kind), [.check(false), .check(true), .check(false), .bullet, .bullet, .text])
        XCTAssertEqual(lines.map(\.text), ["a", "b", "c", "d", "e", "plain"])
    }

    func testToggleKeepsIndentAndNormalizesEmptyBox() {
        XCTAssertEqual(NoteLine.toggleCheck(at: 0, in: "[] a"), "[x] a")
        XCTAssertEqual(NoteLine.toggleCheck(at: 1, in: "x\n  [x] b"), "x\n  [ ] b")
        XCTAssertEqual(NoteLine.toggleCheck(at: 0, in: "- not a box"), "- not a box")
    }
}

final class NotesFileTests: XCTestCase {
    func testOldFileWithMissingFieldsStillLoads() throws {
        let json = #"{"notes":[{"id":"7C9E6B2A-1F64-4C8E-9A57-3D2B1E0F4A11","title":"Hi","body":"[ ] x"}],"stages":[{"id":"todo","tone":"todo"}]}"#
        let file = try NoteStore.decodeFile(Data(json.utf8))
        XCTAssertEqual(file.version, 1)
        XCTAssertEqual(file.notes.count, 1)
        XCTAssertEqual(file.notes[0].title, "Hi")
        XCTAssertEqual(file.notes[0].color, .yellow)
        XCTAssertEqual(file.stages.map(\.id), ["todo"])
    }

    func testUnknownValuesFallBackInsteadOfFailing() throws {
        let json = #"""
        {"version":1,"notes":[{"title":"A","color":"neon","alarm":{"isOn":true,"repeatRule":"hourly"},"futureField":42},
                              "not a note",
                              {"title":"B"}],
         "stages":[{"id":"todo","tone":"sometime"}]}
        """#
        let file = try NoteStore.decodeFile(Data(json.utf8))
        XCTAssertEqual(file.notes.map(\.title), ["A", "B"])
        XCTAssertEqual(file.notes[0].color, .yellow)
        XCTAssertEqual(file.notes[0].alarm.repeatRule, .never)
        XCTAssertTrue(file.notes[0].alarm.isOn)
        XCTAssertEqual(file.stages[0].tone, .custom)
    }

    func testNewerVersionIsReported() throws {
        let file = try NoteStore.decodeFile(Data(#"{"version":99,"notes":[]}"#.utf8))
        XCTAssertGreaterThan(file.version, NoteStore.fileVersion)
    }

    func testUnreadableFileThrows() {
        XCTAssertThrowsError(try NoteStore.decodeFile(Data("not json".utf8)))
        XCTAssertThrowsError(try NoteStore.decodeFile(Data(#"{"stages":[]}"#.utf8)))
    }

    func testRoundTrip() throws {
        var note = Note()
        note.title = "Round"
        note.body = "[x] done\n- bullet"
        note.color = .lilac
        note.alarm.isOn = true
        note.alarm.repeatRule = .weekdays
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let notesData = try encoder.encode([note])
        let json = #"{"version":1,"notes":"# + String(decoding: notesData, as: UTF8.self) + "}"
        let file = try NoteStore.decodeFile(Data(json.utf8))
        XCTAssertEqual(file.notes.first?.title, "Round")
        XCTAssertEqual(file.notes.first?.color, .lilac)
        XCTAssertEqual(file.notes.first?.alarm.repeatRule, .weekdays)
        XCTAssertEqual(file.notes.first?.id, note.id)
    }
}

final class UpdateCheckerTests: XCTestCase {
    func testVersionComparison() {
        XCTAssertTrue(UpdateChecker.isNewer("v0.1.3", than: "0.1.2"))
        XCTAssertTrue(UpdateChecker.isNewer("0.2.0", than: "0.1.9"))
        XCTAssertTrue(UpdateChecker.isNewer("1.0", than: "0.9.9"))
        XCTAssertFalse(UpdateChecker.isNewer("v0.1.2", than: "0.1.2"))
        XCTAssertFalse(UpdateChecker.isNewer("0.1.2", than: "0.1.2-dev"))
        XCTAssertFalse(UpdateChecker.isNewer("0.1.1", than: "0.1.2"))
        XCTAssertEqual(UpdateChecker.clean("v0.1.3"), "0.1.3")
    }
}

final class AlarmTests: XCTestCase {
    func testPassedOneOffAlarmIsExpiredAndRefreshedWhenSwitchedOn() {
        var alarm = Alarm()
        alarm.date = Date().addingTimeInterval(-3600)
        XCTAssertTrue(alarm.isExpired)
        alarm.setOn(true)
        XCTAssertTrue(alarm.isOn)
        XCTAssertFalse(alarm.isExpired)
        XCTAssertGreaterThan(alarm.date, Date())
    }

    func testFutureAndRepeatingAlarmsKeepTheirTime() {
        var future = Alarm()
        let date = Date().addingTimeInterval(7200)
        future.date = date
        future.setOn(true)
        XCTAssertEqual(future.date, date)

        var daily = Alarm()
        let past = Date().addingTimeInterval(-7200)
        daily.date = past
        daily.repeatRule = .daily
        XCTAssertFalse(daily.isExpired)
        daily.setOn(true)
        XCTAssertEqual(daily.date, past)
    }

    func testNextFullHourIsTheComingHour() {
        let next = Alarm.nextFullHour()
        XCTAssertGreaterThan(next.timeIntervalSinceNow, 0)
        XCTAssertLessThanOrEqual(next.timeIntervalSinceNow, 3660)
        XCTAssertEqual(Calendar.current.dateComponents([.minute, .second], from: next), DateComponents(minute: 0, second: 0))
    }

    func testRepeatingAlarmTurnedOneOffMovesToItsNextTime() {
        var alarm = Alarm()
        let lastWeek = Date().addingTimeInterval(-7 * 86_400)
        alarm.date = lastWeek
        alarm.repeatRule = .daily
        alarm.isOn = true
        alarm.setRepeat(.never)
        XCTAssertFalse(alarm.isExpired)
        let cal = Calendar.current
        // "Within a day" on the calendar: the day the clocks go back is 25 hours long.
        XCTAssertLessThanOrEqual(alarm.date, cal.date(byAdding: .day, value: 1, to: Date()) ?? .distantFuture)
        XCTAssertEqual(cal.dateComponents([.hour, .minute], from: alarm.date), cal.dateComponents([.hour, .minute], from: lastWeek))

        var off = Alarm()
        off.date = lastWeek
        off.repeatRule = .daily
        off.setRepeat(.never)
        XCTAssertEqual(off.date, lastWeek)
    }

    func testSwitchingOffKeepsTheDate() {
        var alarm = Alarm()
        let past = Date().addingTimeInterval(-60)
        alarm.date = past
        alarm.setOn(false)
        XCTAssertFalse(alarm.isOn)
        XCTAssertEqual(alarm.date, past)
    }
}

final class LanguageTests: XCTestCase {
    func testLocaleUsesTheAppLanguage() {
        for language in AppLanguage.allCases {
            XCTAssertEqual(language.locale.language.languageCode?.identifier, language.rawValue)
            XCTAssertEqual(language.locale.region, Locale.current.region)
            XCTAssertEqual(language.locale.hourCycle, Locale.current.hourCycle)
        }
    }

    func testConfirmationStringsFillTheirPlaceholders() {
        for language in AppLanguage.allCases {
            let s = language.strings
            XCTAssertTrue(s.deleteConfirm("Groceries").contains("Groceries"))
            XCTAssertTrue(s.removeStage("Waiting").contains("Waiting"))
            let body = s.removeStageBody(count: 3, target: "Done")
            XCTAssertTrue(body.contains("3") && body.contains("Done"))
            XCTAssertFalse(body.contains("{"))
            for text in [s.emptyTrashConfirm(4), s.trashHint(30), s.backupHint(14), s.updateAvailable("1.0"), s.alarmSnooze(10)] {
                XCTAssertFalse(text.contains("{"), text)
            }
        }
    }
}

@MainActor
final class TitleFieldTests: XCTestCase {
    func testFieldEditorTakesTheThemeAccent() {
        let field = TitleField.Field()
        guard let cell = field.cell as? TitleField.Cell else { return XCTFail("TitleField.Field must use TitleField.Cell") }
        cell.accent = .systemOrange
        let editor = NSTextView()
        _ = cell.setUpFieldEditorAttributes(editor)
        XCTAssertEqual(editor.insertionPointColor, .systemOrange)
        XCTAssertNotNil(editor.selectedTextAttributes[.backgroundColor])
    }
}

/// A scratch folder per test, removed afterwards.
private func scratchFolder() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sticco-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@MainActor
final class TrashTests: XCTestCase {
    func testDeletedNoteGoesToTrashAndComesBack() {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote()
        store.update(note.id) { $0.title = "Keep me"; $0.isOpen = true }

        store.moveToTrash(note.id)
        XCTAssertNil(store.note(note.id))
        XCTAssertEqual(store.trash.first?.id, note.id)
        XCTAssertNotNil(store.trash.first?.deletedAt)
        XCTAssertEqual(store.trash.first?.isOpen, false)

        store.restore(note.id)
        XCTAssertEqual(store.note(note.id)?.title, "Keep me")
        XCTAssertNil(store.note(note.id)?.deletedAt)
        XCTAssertTrue(store.trash.isEmpty)
    }

    func testTrashSurvivesARelaunch() {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote()
        store.update(note.id) { $0.title = "Gone for now" }
        store.moveToTrash(note.id)
        store.saveNow()

        let reopened = NoteStore(directory: dir)
        XCTAssertNil(reopened.note(note.id))
        XCTAssertEqual(reopened.trash.map(\.title), ["Gone for now"])
        XCTAssertNotNil(reopened.trash.first?.deletedAt)
    }

    func testOldNotesArePurgedAndRecentOnesKept() {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let old = store.createNote(), recent = store.createNote()
        store.moveToTrash(old.id)
        store.moveToTrash(recent.id)
        store.purgeTrash(now: Date().addingTimeInterval(Double(NoteStore.trashDays - 1) * 86_400))
        XCTAssertEqual(store.trash.count, 2)
        store.purgeTrash(now: Date().addingTimeInterval(Double(NoteStore.trashDays + 1) * 86_400))
        XCTAssertTrue(store.trash.isEmpty)
    }

    func testRestoredNoteWhoseStageIsGoneLandsInTheFirstStage() {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote(stageID: "done")
        store.moveToTrash(note.id)
        store.setStages([Stage.defaults[0], Stage.defaults[1]])
        store.restore(note.id)
        XCTAssertEqual(store.note(note.id)?.stageID, "todo")
    }

    func testFileWithoutTrashStillLoads() throws {
        let file = try NoteStore.decodeFile(Data(#"{"version":1,"notes":[{"title":"A"}]}"#.utf8))
        XCTAssertTrue(file.trash.isEmpty)
        let withTrash = try NoteStore.decodeFile(Data(#"{"version":1,"notes":[],"trash":[{"title":"B","deletedAt":"2026-12-01T10:00:00Z"},"junk"]}"#.utf8))
        XCTAssertEqual(withTrash.trash.map(\.title), ["B"])
        XCTAssertNotNil(withTrash.trash.first?.deletedAt)
    }
}

@MainActor
final class BackupTests: XCTestCase {
    private func day(_ offset: Int) -> Date { Calendar.current.date(byAdding: .day, value: offset, to: Date())! }

    func testOneBackupPerDayAndOldOnesArePruned() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("notes.json")
        let backups = dir.appendingPathComponent("Backups", isDirectory: true)
        XCTAssertNil(Backups.backUpIfNeeded(file, in: backups), "nothing to back up before the first save")

        try Data("{}".utf8).write(to: file)
        XCTAssertNotNil(Backups.backUpIfNeeded(file, in: backups, now: day(0)))
        XCTAssertNil(Backups.backUpIfNeeded(file, in: backups, now: day(0)), "only once per day")

        for offset in 1...20 { Backups.backUpIfNeeded(file, in: backups, now: day(offset)) }
        let kept = Backups.list(in: backups)
        XCTAssertEqual(kept.count, Backups.keep)
        XCTAssertEqual(kept.first?.lastPathComponent, Backups.dailyName(for: day(20)))
    }

    func testBackupKeepsWhatWasOnDiskBeforeTheSave() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote()
        store.update(note.id) { $0.title = "First" }
        store.saveNow()
        XCTAssertTrue(Backups.list(in: store.backupsDirectory).isEmpty, "the first save has nothing older to keep")

        // The next save replaces a file that has no backup for today yet, so that file is set aside first.
        store.update(note.id) { $0.title = "Second" }
        store.saveNow()
        let copy = store.backupsDirectory.appendingPathComponent(Backups.dailyName(for: Date()))
        let saved = try NoteStore.decodeFile(Data(contentsOf: copy))
        XCTAssertEqual(saved.notes.first { $0.id == note.id }?.title, "First")
    }

    func testRestoreReplacesNotesAndSetsTheCurrentOnesAside() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote()
        store.update(note.id) { $0.title = "Before" }
        store.saveNow()
        let backup = dir.appendingPathComponent("picked.json")
        try FileManager.default.copyItem(at: dir.appendingPathComponent("notes.json"), to: backup)

        store.update(note.id) { $0.title = "After" }
        let extra = store.createNote()
        try store.restoreBackup(from: backup)
        XCTAssertEqual(store.note(note.id)?.title, "Before")
        XCTAssertNil(store.note(extra.id))

        let aside = Backups.list(in: store.backupsDirectory).first { $0.lastPathComponent.hasSuffix("-before-restore.json") }
        let kept = try NoteStore.decodeFile(Data(contentsOf: XCTUnwrap(aside)))
        XCTAssertEqual(kept.notes.first { $0.id == note.id }?.title, "After")
        XCTAssertEqual(NoteStore(directory: dir).note(note.id)?.title, "Before", "the restored notes are on disk")
    }

    func testRestoreChangesNothingWhenTheCurrentNotesCannotBeSetAside() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote()
        store.update(note.id) { $0.title = "Mine" }
        store.saveNow()
        let backup = dir.appendingPathComponent("picked.json")
        try Data(#"{"version":1,"notes":[{"title":"From backup"}]}"#.utf8).write(to: backup)
        // A plain file where the Backups folder should be: the safety copy can't be made.
        try Data().write(to: store.backupsDirectory)
        XCTAssertThrowsError(try store.restoreBackup(from: backup))
        XCTAssertEqual(store.note(note.id)?.title, "Mine")
        XCTAssertEqual(NoteStore(directory: dir).note(note.id)?.title, "Mine")
    }

    func testBackupIsDatedWhenItWasMadeNotWhenTheNotesWereSaved() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let file = dir.appendingPathComponent("notes.json")
        try Data("{}".utf8).write(to: file)
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7 * 86_400)], ofItemAtPath: file.path)
        let copy = try XCTUnwrap(Backups.backUpIfNeeded(file, in: dir.appendingPathComponent("Backups")))
        let made = try XCTUnwrap(copy.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
        XCTAssertLessThan(abs(made.timeIntervalSinceNow), 60)
    }

    func testOnlyDatedFilesCountAsBackups() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try Data("{}".utf8).write(to: dir.appendingPathComponent("notes-my-own-file.json"))   // 21 characters, not a date
        try Data("{}".utf8).write(to: dir.appendingPathComponent("notes-2026-12-06.json"))
        XCTAssertEqual(Backups.list(in: dir).map(\.lastPathComponent), ["notes-2026-12-06.json"])
    }

    func testRepeatedIdsGetANewOneInsteadOfBeingDropped() throws {
        let id = "7C9E6B2A-1F64-4C8E-9A57-3D2B1E0F4A11"
        let json = #"{"version":1,"notes":[{"id":"\#(id)","title":"A"},{"id":"\#(id)","title":"B"}],"trash":[{"id":"\#(id)","title":"C"}]}"#
        let file = try NoteStore.decodeFile(Data(json.utf8))
        XCTAssertEqual(file.notes.map(\.title), ["A", "B"])
        XCTAssertEqual(Set((file.notes + file.trash).map(\.id)).count, 3)
    }

    func testRestoreRefusesFilesItCannotUse() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote()
        let garbage = dir.appendingPathComponent("garbage.json"), newer = dir.appendingPathComponent("newer.json")
        try Data("not json".utf8).write(to: garbage)
        try Data(#"{"version":99,"notes":[]}"#.utf8).write(to: newer)
        XCTAssertThrowsError(try store.restoreBackup(from: garbage))
        XCTAssertThrowsError(try store.restoreBackup(from: newer))
        XCTAssertNotNil(store.note(note.id), "a refused restore changes nothing")
    }
}

final class MarkdownExportTests: XCTestCase {
    func testChecklistBulletsAndTextBecomeMarkdown() {
        var note = Note()
        note.body = "[x] Done\n[ ] Open\n- Bullet\nFirst line\nSecond line\n\nAfter a gap"
        let md = MarkdownExport.markdown(for: note, title: "Trip", stage: "In progress")
        XCTAssertEqual(md, "# Trip\n\n_In progress_\n\n- [x] Done\n- [ ] Open\n- Bullet\n\nFirst line  \nSecond line\n\nAfter a gap\n")
    }

    func testFileNamesAreSafeAndUnique() {
        var taken = Set<String>()
        XCTAssertEqual(MarkdownExport.fileName(for: "Plan: a/b", taken: &taken), "Plan- a-b.md")
        XCTAssertEqual(MarkdownExport.fileName(for: "Plan: a/b", taken: &taken), "Plan- a-b 2.md")
        XCTAssertEqual(MarkdownExport.fileName(for: "  ", taken: &taken), "Note.md")
        XCTAssertEqual(MarkdownExport.fileName(for: "장보기 목록", taken: &taken), "장보기 목록.md")
    }

    func testExportWritesOneFilePerNote() throws {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        var a = Note(), b = Note()
        a.title = "Same"; b.title = "Same"
        let count = try MarkdownExport.export([a, b], to: dir.appendingPathComponent("out"), untitled: "Untitled") { _ in "Done" }
        XCTAssertEqual(count, 2)
        let names = try FileManager.default.contentsOfDirectory(atPath: dir.appendingPathComponent("out").path).sorted()
        XCTAssertEqual(names, ["Same 2.md", "Same.md"])
    }
}

final class ListContinuationTests: XCTestCase {
    private func edit(_ text: String, at location: Int? = nil) -> ListContinuation.Edit? {
        ListContinuation.edit(in: text, at: location ?? (text as NSString).length)
    }

    func testReturnContinuesTheListTheCursorIsIn() {
        XCTAssertEqual(edit("[ ] milk"), .init(range: NSRange(location: 8, length: 0), replacement: "\n[ ] "))
        XCTAssertEqual(edit("[x] done")?.replacement, "\n[ ] ", "a ticked box continues as an empty one")
        XCTAssertEqual(edit("[] short")?.replacement, "\n[ ] ")
        XCTAssertEqual(edit("- 우유")?.replacement, "\n- ")
        XCTAssertEqual(edit("• a")?.replacement, "\n• ")
        XCTAssertEqual(edit("* a")?.replacement, "\n* ")
        XCTAssertEqual(edit("  - nested")?.replacement, "\n  - ", "the indent is kept")
    }

    func testReturnInTheMiddleSplitsTheItem() {
        XCTAssertEqual(edit("[ ] Buy milk", at: 8), .init(range: NSRange(location: 8, length: 0), replacement: "\n[ ] "))
        XCTAssertEqual(edit("a\n- one\nb", at: 7)?.range, NSRange(location: 7, length: 0), "only the cursor's own line counts")
    }

    func testReturnOnAnEmptyItemEndsTheList() {
        XCTAssertEqual(edit("[ ] "), .init(range: NSRange(location: 0, length: 4), replacement: ""))
        XCTAssertEqual(edit("a\n- \nb", at: 4), .init(range: NSRange(location: 2, length: 2), replacement: ""))
        XCTAssertEqual(edit("  [x]"), .init(range: NSRange(location: 0, length: 5), replacement: ""))
    }

    func testPlainLinesAndTheMarkerItselfGetAnOrdinaryLineBreak() {
        XCTAssertNil(edit("hello"))
        XCTAssertNil(edit(""))
        XCTAssertNil(edit("-no space"))
        XCTAssertNil(edit("[link] text"))
        XCTAssertNil(edit("[ ] milk", at: 0), "before the marker")
        XCTAssertNil(edit("[ ] milk", at: 2), "inside the marker")
        XCTAssertNil(edit("- a\n", at: 4), "the empty line after a list")
        XCTAssertNil(edit("- a", at: 99), "a position outside the text")
    }
}

@MainActor
extension ListContinuationTests {
    func testLinesAreSplitTheWayTheNoteIsRendered() {
        // With "\r\n" line endings the "\r" is part of the line break, so Return on the empty item still ends the list.
        XCTAssertEqual(ListContinuation.edit(in: "- \r\n- b", at: 2), .init(range: NSRange(location: 0, length: 2), replacement: ""))
        // A line separator doesn't start a new line in the rendered note, so the "- " after it is no list.
        XCTAssertNil(ListContinuation.edit(in: "x\u{2028}- b", at: 5))
    }
}

final class BodyEditorTests: XCTestCase {
    /// A text view driven the way AppKit drives it: Return arrives as the `insertNewline:` command.
    private func pressReturn(in text: String, at location: Int? = nil) -> (view: String, bound: String, handled: Bool) {
        var bound = text
        let editor = BodyEditor(text: Binding(get: { bound }, set: { bound = $0 }), font: .systemFont(ofSize: 13), color: .black,
                                surface: .light) {}
        let coordinator = editor.makeCoordinator()
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.delegate = coordinator
        view.string = text
        view.setSelectedRange(NSRange(location: location ?? (text as NSString).length, length: 0))
        let handled = coordinator.textView(view, doCommandBy: #selector(NSResponder.insertNewline(_:)))
        return (view.string, bound, handled)
    }

    func testReturnContinuesAChecklistAndTellsTheBinding() {
        let result = pressReturn(in: "[x] Write notes")
        XCTAssertTrue(result.handled)
        XCTAssertEqual(result.view, "[x] Write notes\n[ ] ")
        XCTAssertEqual(result.bound, result.view)
    }

    func testReturnOnAnEmptyItemRemovesTheMarker() {
        let result = pressReturn(in: "- a\n- ")
        XCTAssertTrue(result.handled)
        XCTAssertEqual(result.view, "- a\n")
        XCTAssertEqual(result.bound, "- a\n")
    }

    func testPlainTextIsLeftToTheTextView() {
        let result = pressReturn(in: "hello")
        XCTAssertFalse(result.handled)
        XCTAssertEqual(result.view, "hello")
    }

    func testEditsTheTextViewDoesNotAnnounceStillReachTheNote() {
        var bound = "keep this"
        let editor = BodyEditor(text: Binding(get: { bound }, set: { bound = $0 }), font: .systemFont(ofSize: 13), color: .black,
                                surface: .light) {}
        let coordinator = editor.makeCoordinator()
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 200, height: 100))
        view.string = bound
        view.textStorage?.delegate = coordinator
        // What undo does in TextKit 2: it edits the storage directly, without textDidChange.
        view.textStorage?.replaceCharacters(in: NSRange(location: 5, length: 4), with: "it all")
        XCTAssertEqual(bound, "keep it all")

        coordinator.replacing = true
        view.textStorage?.replaceCharacters(in: NSRange(location: 0, length: 11), with: "from the note")
        XCTAssertEqual(bound, "keep it all", "the note's own text being put in is not written back")
    }

    func testEscEndsTheEdit() {
        var ended = false
        let editor = BodyEditor(text: .constant("x"), font: .systemFont(ofSize: 13), color: .black, surface: .light) { ended = true }
        XCTAssertTrue(editor.makeCoordinator().textView(NSTextView(), doCommandBy: #selector(NSResponder.cancelOperation(_:))))
        XCTAssertTrue(ended)
    }
}

final class TextSizeTests: XCTestCase {
    func testStepsStayWithinTheList() {
        XCTAssertEqual(AppSettings.textScale(steppedFrom: 1, by: 1), 1.15)
        XCTAssertEqual(AppSettings.textScale(steppedFrom: 1, by: -1), 0.85)
        XCTAssertEqual(AppSettings.textScale(steppedFrom: 1.5, by: 1), 1.5)
        XCTAssertEqual(AppSettings.textScale(steppedFrom: 0.85, by: -1), 0.85)
        XCTAssertEqual(AppSettings.textScale(steppedFrom: 1.2, by: 0), 1.15, "a stored value that is not a step snaps to the nearest one")
        XCTAssertEqual(AppSettings.textScale(steppedFrom: 99, by: 0), 1.5)
    }
}

@MainActor
final class AlarmActionTests: XCTestCase {
    func testMarkDoneMovesTheNoteToTheDoneStageAndStopsAOneOffAlarm() {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let once = store.createNote(), daily = store.createNote()
        store.update(once.id) { $0.alarm.isOn = true }
        store.update(daily.id) { $0.alarm.isOn = true; $0.alarm.repeatRule = .daily }

        store.markDone(once.id)
        store.markDone(daily.id)
        XCTAssertEqual(store.note(once.id)?.stageID, "done")
        XCTAssertEqual(store.note(once.id)?.alarm.isOn, false)
        XCTAssertEqual(store.note(daily.id)?.stageID, "done")
        XCTAssertEqual(store.note(daily.id)?.alarm.isOn, true, "a repeating alarm keeps repeating")
    }

    func testMarkDoneUsesTheLastStageWhenThereIsNoDoneStage() {
        let dir = scratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        store.setStages([Stage.defaults[0], Stage(id: "review", customName: "Review", tone: .custom)])
        let note = store.createNote()
        store.markDone(note.id)
        XCTAssertEqual(store.note(note.id)?.stageID, "review")
    }
}

@MainActor
final class BodyEditorKeyTests: XCTestCase {
    /// The real path of a key press: keyDown → the input system → `insertNewline:` → the editor's delegate.
    func testAReturnKeyPressContinuesTheList() throws {
        var bound = "- alpha"
        let editor = BodyEditor(text: Binding(get: { bound }, set: { bound = $0 }), font: .systemFont(ofSize: 13), color: .black,
                                surface: .light) {}
        let coordinator = editor.makeCoordinator()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: [.titled], backing: .buffered, defer: false)
        let view = NSTextView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        view.delegate = coordinator
        view.string = bound
        window.contentView?.addSubview(view)
        window.makeFirstResponder(view)
        view.setSelectedRange(NSRange(location: 7, length: 0))

        let press = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                                                   context: nil, characters: "\r", charactersIgnoringModifiers: "\r", isARepeat: false, keyCode: 36))
        view.keyDown(with: press)
        XCTAssertEqual(view.string, "- alpha\n- ")
        XCTAssertEqual(bound, "- alpha\n- ")

        view.keyDown(with: press)
        XCTAssertEqual(view.string, "- alpha\n", "Return on the empty item ends the list")
        XCTAssertEqual(bound, "- alpha\n")
    }
}

final class UpdaterTests: XCTestCase {
    func testInAppUpdatesNeedAKeyAndASafeFeed() {
        let feed = "https://github.com/tail-s/sticco/releases/latest/download/appcast.xml"
        XCTAssertTrue(Updater.canUpdate(["SUPublicEDKey": "c3RpY2Nv", "SUFeedURL": feed]))
        XCTAssertFalse(Updater.canUpdate(["SUPublicEDKey": "", "SUFeedURL": feed]), "a build without an update key")
        XCTAssertFalse(Updater.canUpdate(["SUFeedURL": feed]))
        XCTAssertFalse(Updater.canUpdate(["SUPublicEDKey": "c3RpY2Nv", "SUFeedURL": "http://example.com/appcast.xml"]))
        XCTAssertTrue(Updater.canUpdate(["SUPublicEDKey": "c3RpY2Nv", "SUFeedURL": "http://127.0.0.1:8000/appcast.xml"]),
                      "a feed on this Mac, for trying an update before a release")
    }
}
