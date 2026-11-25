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
