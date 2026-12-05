import AppKit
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
