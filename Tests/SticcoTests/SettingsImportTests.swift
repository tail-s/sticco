import AppKit
import Carbon
import XCTest
@testable import Sticco

final class FirstLaunchLanguageTests: XCTestCase {
    func testPicksTheFirstSystemLanguageSticcoSpeaks() {
        XCTAssertEqual(AppLanguage.preferred(from: ["ko-KR"]), .ko)
        XCTAssertEqual(AppLanguage.preferred(from: ["ja-JP"]), .ja)
        XCTAssertEqual(AppLanguage.preferred(from: ["fr-FR", "ja"]), .ja)
        XCTAssertEqual(AppLanguage.preferred(from: ["en-GB", "ko-KR"]), .en)
        XCTAssertEqual(AppLanguage.preferred(from: ["zh-Hans-CN", "ko"]), .ko)
        XCTAssertEqual(AppLanguage.preferred(from: ["fr"]), .en)
        XCTAssertEqual(AppLanguage.preferred(from: []), .en)
    }

    func testOnlyAFreshInstallCountsAsFirstLaunch() {
        XCTAssertTrue(AppSettings.isFirstLaunch(stored: [:], notesFileExists: false))
        XCTAssertTrue(AppSettings.isFirstLaunch(stored: ["AppleLanguages": ["ko"]], notesFileExists: false),
                      "system-wide values are not Sticco's")
        XCTAssertFalse(AppSettings.isFirstLaunch(stored: [:], notesFileExists: true))
        XCTAssertFalse(AppSettings.isFirstLaunch(stored: ["themeID": "paper"], notesFileExists: false))
        XCTAssertFalse(AppSettings.isFirstLaunch(stored: ["SUHasLaunchedBefore": true], notesFileExists: false))
    }
}

final class HotKeyTests: XCTestCase {
    private let cmd = UInt32(cmdKey), option = UInt32(optionKey), control = UInt32(controlKey), shift = UInt32(shiftKey)
    private let n = UInt32(kVK_ANSI_N)

    func testStoredValueRoundTrips() {
        let custom = HotKey(keyCode: UInt32(kVK_ANSI_J), modifiers: control | option)
        XCTAssertEqual(HotKey.fromSetting(HotKey.settingValue(custom)), custom)
        XCTAssertNil(HotKey.fromSetting(HotKey.settingValue(nil)), "off stays off")
        XCTAssertEqual(HotKey.fromSetting(nil), .default, "nothing stored means the default")
        XCTAssertEqual(HotKey.fromSetting(["keyCode": "N"]), .default)
        XCTAssertEqual(HotKey.fromSetting(42), .default)
        XCTAssertEqual(HotKey.default, HotKey(keyCode: n, modifiers: cmd | option))
    }

    func testRecordingRules() {
        XCTAssertEqual(HotKey.recorded(keyCode: UInt32(kVK_Escape), modifiers: 0), .cancel)
        XCTAssertEqual(HotKey.recorded(keyCode: UInt32(kVK_Escape), modifiers: option), .cancel)
        XCTAssertEqual(HotKey.recorded(keyCode: UInt32(kVK_Delete), modifiers: 0), .turnOff)
        XCTAssertEqual(HotKey.recorded(keyCode: UInt32(kVK_ForwardDelete), modifiers: 0), .turnOff)
        XCTAssertEqual(HotKey.recorded(keyCode: UInt32(kVK_Delete), modifiers: option | cmd),
                       .hotKey(HotKey(keyCode: UInt32(kVK_Delete), modifiers: option | cmd)))
        for mods in [option, control, cmd | option, cmd | shift, control | shift, cmd | shift | option] {
            XCTAssertEqual(HotKey.recorded(keyCode: n, modifiers: mods), .hotKey(HotKey(keyCode: n, modifiers: mods)))
        }
        // ⌘ alone would take a shortcut from every app; no modifier or ⇧ alone types text.
        for mods in [0, shift, cmd] {
            XCTAssertEqual(HotKey.recorded(keyCode: n, modifiers: mods), .needsModifier)
        }
        XCTAssertEqual(HotKey.recorded(keyCode: UInt32(kVK_Delete), modifiers: cmd), .needsModifier)
    }

    func testCarbonModifiersFromEventFlags() {
        XCTAssertEqual(HotKey.carbonModifiers([.command, .option]), cmd | option)
        XCTAssertEqual(HotKey.carbonModifiers([.control, .shift, .capsLock, .function]), control | shift)
        XCTAssertEqual(HotKey.carbonModifiers([]), 0)
    }

    func testModifierSymbolsUseTheMenuOrder() {
        XCTAssertEqual(HotKey.symbols(cmd | option | control | shift), "⌃⌥⇧⌘")
        XCTAssertEqual(HotKey.symbols(cmd | option), "⌥⌘")
        XCTAssertEqual(HotKey.symbols(shift | cmd), "⇧⌘")
        XCTAssertEqual(HotKey.symbols(0), "")
    }

    func testSpecialKeyNames() {
        let expected: [Int: String] = [
            kVK_Return: "↩", kVK_Tab: "⇥", kVK_Space: "Space", kVK_Delete: "⌫", kVK_ForwardDelete: "⌦", kVK_Escape: "⎋",
            kVK_LeftArrow: "←", kVK_RightArrow: "→", kVK_UpArrow: "↑", kVK_DownArrow: "↓",
            kVK_F1: "F1", kVK_F12: "F12", kVK_F13: "F13", kVK_F20: "F20",
            kVK_Home: "Home", kVK_End: "End", kVK_PageUp: "Page Up", kVK_PageDown: "Page Down",
        ]
        for (code, name) in expected { XCTAssertEqual(HotKey.specialKeyName(UInt32(code)), name) }
        XCTAssertNil(HotKey.specialKeyName(n), "letters come from the keyboard layout")
        XCTAssertEqual(HotKey(keyCode: UInt32(kVK_F5), modifiers: control | option).display, "⌃⌥F5")
        XCTAssertEqual(HotKey(keyCode: UInt32(kVK_Space), modifiers: cmd | shift).display, "⇧⌘Space")
    }

    func testLetterKeysReadFromTheASCIILayout() {
        let name = HotKey.keyName(n)
        XCTAssertEqual(name.count, 1)
        XCTAssertEqual(name, name.uppercased())
        XCTAssertTrue(HotKey.default.display.hasPrefix("⌥⌘"))
    }
}

final class StickiesTextTests: XCTestCase {
    func testTitleIsTheFirstNonEmptyLine() throws {
        let note = try XCTUnwrap(StickiesImport.split("\n \n  Groceries  \n\n\nMilk\nEggs  \n\n\t\n"))
        XCTAssertEqual(note.title, "Groceries")
        XCTAssertEqual(note.body, "Milk\nEggs")
        XCTAssertEqual(StickiesImport.split("Only a title")?.body, "")
    }

    func testEmptyNotesAreSkipped() {
        XCTAssertNil(StickiesImport.split(""))
        XCTAssertNil(StickiesImport.split(" \n\t\r\n\u{2028}"))
        XCTAssertNil(StickiesImport.split("\u{FFFC}\n \u{FFFC}"), "images alone are no text")
    }

    func testTheImportQuestionCountsOneNoteInTheSingular() {
        XCTAssertEqual(Strings.en.importConfirm(1), "Import 1 note from Stickies?")
        XCTAssertEqual(Strings.en.importConfirm(3), "Import 3 notes from Stickies?")
        for s in [Strings.en, Strings.ko, Strings.ja] {
            XCTAssertTrue(s.importConfirm(1).contains("1"))
            XCTAssertFalse(s.importConfirm(2).contains("{count}"))
        }
    }

    func testLineEndingsBecomeNewlines() throws {
        let note = try XCTUnwrap(StickiesImport.split("Title\r\nOne\rTwo\u{2028}Three\u{2029}Four"))
        XCTAssertEqual(note.title, "Title")
        XCTAssertEqual(note.body, "One\nTwo\nThree\nFour")
    }

    func testListMarkersBecomeSticcoBullets() throws {
        let text = "List\n•\tMilk\n\t◦\tOat\n\t\t▪\tBarista\n–\tEggs\n-\tBread\n⁃\tButter"
        let note = try XCTUnwrap(StickiesImport.split(text))
        XCTAssertEqual(note.body, "- Milk\n  - Oat\n    - Barista\n- Eggs\n- Bread\n- Butter")
        XCTAssertEqual(NoteLine.parse(note.body).map(\.kind), Array(repeating: .bullet, count: 6))
    }

    func testOtherTextIsLeftAlone() {
        let text = "a • b\n-word\n•no tab\n\tindented\n1.\tFirst"
        XCTAssertEqual(StickiesImport.normalize(text), text)
    }

    func testListParagraphsGetTheirMarkers() {
        func para(_ text: String, _ lists: [NSTextList]) -> NSAttributedString {
            let style = NSMutableParagraphStyle()
            style.textLists = lists
            return NSAttributedString(string: text, attributes: [.paragraphStyle: style])
        }
        let disc = NSTextList(markerFormat: .disc, options: 0)
        let circle = NSTextList(markerFormat: .circle, options: 0)
        let numbered = NSTextList(markerFormat: NSTextList.MarkerFormat("{decimal}."), options: 0)
        let text = NSMutableAttributedString()
        text.append(para("Title\n", []))
        text.append(para("One\n", [disc]))
        text.append(para("Two\n", [disc, circle]))
        text.append(para("\t•\tOlder\n", [disc])) // a marker kept in the text isn't doubled
        text.append(para("First\n", [numbered]))
        text.append(para("Second\n", [numbered]))
        text.append(para("After", []))
        XCTAssertEqual(StickiesImport.plainText(text), "Title\n- One\n  - Two\n- Older\n1. First\n2. Second\nAfter")
    }
}

@MainActor
final class StickiesImportTests: XCTestCase {
    private var folder: URL!

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("sticco-import-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: folder)
    }

    @discardableResult
    private func writePackage(_ name: String, _ text: String, created: Date? = nil, modified: Date? = nil) throws -> URL {
        try writePackage(name, NSAttributedString(string: text, attributes: [.font: NSFont.systemFont(ofSize: 13)]),
                         created: created, modified: modified)
    }

    private func writePackage(_ name: String, _ string: NSAttributedString, created: Date? = nil, modified: Date? = nil) throws -> URL {
        let wrapper = try XCTUnwrap(string.rtfdFileWrapper(from: NSRange(location: 0, length: string.length), documentAttributes: [:]))
        let url = folder.appendingPathComponent("\(name).rtfd")
        try wrapper.write(to: url, options: .atomic, originalContentsURL: nil)
        var dates: [FileAttributeKey: Any] = [:]
        if let created { dates[.creationDate] = created }
        if let modified { dates[.modificationDate] = modified }
        if !dates.isEmpty { try FileManager.default.setAttributes(dates, ofItemAtPath: url.path) }
        return url
    }

    func testImportsPackagesFromAFolder() throws {
        let created = Date(timeIntervalSince1970: 1_600_000_000)
        let edited = Date(timeIntervalSince1970: 1_700_000_000)
        try writePackage("A1B2", "Groceries\r\n•\tMilk\r\n\t◦\tOat\r\n", created: created, modified: edited)
        try writePackage("C3D4", "Older note\nbody", created: created, modified: created)
        try writePackage("E5F6", " \n\t\n")
        try Data("not a note".utf8).write(to: folder.appendingPathComponent("StickiesState.plist"))

        let packages = try StickiesImport.packages(in: [folder])
        XCTAssertEqual(packages.map(\.lastPathComponent), ["A1B2.rtfd", "C3D4.rtfd", "E5F6.rtfd"])
        let result = StickiesImport.read(packages, stageID: "todo")
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(result.notes.map(\.title), ["Groceries", "Older note"], "newest edit first; the empty note is skipped")
        let note = result.notes[0]
        XCTAssertEqual(note.body, "- Milk\n  - Oat")
        XCTAssertEqual(note.createdAt.timeIntervalSince1970, created.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(note.updatedAt.timeIntervalSince1970, edited.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(note.color, .yellow)
        XCTAssertEqual(note.stageID, "todo")
        XCTAssertFalse(note.isOpen)
        XCTAssertNil(note.frame)
    }

    func testImagesAreLeftOut() throws {
        func image() throws -> NSAttributedString {
            let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 2, pixelsHigh: 2, bitsPerSample: 8,
                                                     samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                                     bytesPerRow: 0, bitsPerPixel: 0))
            let file = FileWrapper(regularFileWithContents: try XCTUnwrap(rep.representation(using: .png, properties: [:])))
            file.preferredFilename = "image.png"
            return NSAttributedString(attachment: NSTextAttachment(fileWrapper: file))
        }
        let font: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13)]
        let onlyImage = try writePackage("Image", image())
        let mixed = NSMutableAttributedString(string: "Title\nline ", attributes: font)
        mixed.append(try image())
        mixed.append(NSAttributedString(string: " after", attributes: font))
        let withText = try writePackage("Mixed", mixed)
        // Stickies' images come back as U+FFFC, which is what has to be left out.
        let read = try NSAttributedString(url: onlyImage, options: [.documentType: NSAttributedString.DocumentType.rtfd],
                                          documentAttributes: nil)
        XCTAssertEqual(read.string, "\u{FFFC}")

        let result = StickiesImport.read([onlyImage, withText], stageID: "todo")
        XCTAssertEqual(result.failed, 0)
        XCTAssertEqual(result.notes.map(\.title), ["Title"], "a note with only an image is empty")
        XCTAssertEqual(result.notes.first?.body, "line  after")
    }

    func testUnreadablePackagesAreCounted() throws {
        let good = try writePackage("Good", "Kept")
        let broken = folder.appendingPathComponent("Broken.rtfd")
        try FileManager.default.createDirectory(at: broken, withIntermediateDirectories: true)
        let result = StickiesImport.read([good, broken], stageID: "todo")
        XCTAssertEqual(result.notes.map(\.title), ["Kept"])
        XCTAssertEqual(result.failed, 1)
    }

    func testPickedPackagesAndMissingFolders() throws {
        let one = try writePackage("One", "Picked")
        XCTAssertEqual(try StickiesImport.packages(in: [one]), [one])
        XCTAssertThrowsError(try StickiesImport.packages(in: [folder.appendingPathComponent("missing", isDirectory: true)]))
    }

    func testImportedNotesArriveInOneSave() throws {
        let store = NoteStore(directory: folder)
        let before = store.notes.count
        let result = StickiesImport.read([try writePackage("A", "First"), try writePackage("B", "Second")], stageID: store.stages[0].id)
        store.importNotes(result.notes)
        XCTAssertEqual(store.notes.count, before + 2)
        XCTAssertEqual(Set(store.notes.prefix(2).map(\.title)), ["First", "Second"])
        store.saveNow()
        let saved = try NoteStore.decodeFile(Data(contentsOf: folder.appendingPathComponent("notes.json")))
        XCTAssertEqual(saved.notes.count, before + 2)
    }
}
