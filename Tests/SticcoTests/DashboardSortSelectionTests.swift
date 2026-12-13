import XCTest
@testable import Sticco

/// Fixed ids, so ties broken by id are predictable: a higher number sorts first.
private func uuid(_ n: Int) -> UUID { UUID(uuidString: String(format: "00000000-0000-0000-0000-%012d", n))! }

private func note(_ n: Int, title: String = "", body: String = "", created: Double = 0, edited: Double = 0) -> Note {
    var note = Note()
    note.id = uuid(n)
    note.title = title
    note.body = body
    note.createdAt = Date(timeIntervalSince1970: created)
    note.updatedAt = Date(timeIntervalSince1970: edited)
    return note
}

final class DashboardSortTests: XCTestCase {
    func testTheBoardKeepsItsOrderAndPutsNewNotesFirst() {
        let a = Note(), b = Note(), c = Note(), fresh = Note()
        let kept = DashboardSort.keeping([a.id, b.id, c.id], [c, fresh, a, b]).map(\.id)
        XCTAssertEqual(kept, [fresh.id, a.id, b.id, c.id])
        XCTAssertEqual(DashboardSort.keeping([], [b, a]).map(\.id), [b.id, a.id])
    }

    private let untitled = Strings.en.untitled

    private func order(_ sort: DashboardSort, _ notes: [Note]) -> [Int] {
        sort.sorted(notes, untitled: untitled).map { n in (1...99).first { uuid($0) == n.id }! }
    }

    func testEditedPutsTheLatestChangeFirst() {
        let notes = [note(1, created: 300, edited: 100), note(2, created: 100, edited: 300), note(3, created: 200, edited: 200)]
        XCTAssertEqual(order(.edited, notes), [2, 3, 1])
    }

    func testCreatedPutsTheNewestNoteFirst() {
        let notes = [note(1, created: 300, edited: 100), note(2, created: 100, edited: 300), note(3, created: 200, edited: 200)]
        XCTAssertEqual(order(.created, notes), [1, 3, 2])
    }

    func testTitleIsAToZLikeFinder() {
        let notes = [note(1, title: "banana"), note(2, title: "Apple"), note(3, title: "item 10"), note(4, title: "Item 2")]
        // Case doesn't matter and numbers compare by value.
        XCTAssertEqual(order(.title, notes), [2, 1, 4, 3])
    }

    func testUntitledNotesGoByTheirFirstLineOfText() {
        let notes = [
            note(1, title: "Milk"),
            note(2, body: "\n   \n[ ] Bread\n- Zucchini"),   // blank lines are skipped and the checkbox isn't part of the name
            note(3, title: "  ", body: "- Cheese"),        // a title of spaces counts as none
            note(4),                                       // nothing at all: "Untitled"
        ]
        XCTAssertEqual(DashboardSort.displayTitle(notes[1], untitled: untitled), "Bread")
        XCTAssertEqual(DashboardSort.displayTitle(notes[2], untitled: untitled), "Cheese")
        XCTAssertEqual(DashboardSort.displayTitle(notes[3], untitled: untitled), "Untitled")
        XCTAssertEqual(order(.title, notes), [2, 3, 1, 4])
    }

    func testTiesFallBackToNewestCreatedThenId() {
        // Same edit time: the newer note first; same creation time too: the higher id first.
        let edited = [note(1, created: 100, edited: 500), note(2, created: 200, edited: 500), note(3, created: 200, edited: 500)]
        XCTAssertEqual(order(.edited, edited), [3, 2, 1])
        let created = [note(5, created: 100), note(7, created: 100), note(6, created: 100)]
        XCTAssertEqual(order(.created, created), [7, 6, 5])
        // The same title (an untitled note's first line counts too) is broken the same way.
        let titled = [note(1, title: "Plan", created: 100), note(2, body: "Plan", created: 300), note(3, title: "Plan", created: 300)]
        XCTAssertEqual(order(.title, titled), [3, 2, 1])
    }

    func testOrderDoesNotDependOnTheInput() {
        let notes = [note(1, title: "b", created: 1), note(2, title: "a", created: 1), note(3, title: "a", created: 2), note(4, created: 2)]
        for sort in DashboardSort.allCases {
            XCTAssertEqual(order(sort, notes), order(sort, notes.reversed()), "\(sort)")
        }
    }

    func testComparatorMatchesTheSortedList() {
        let a = note(1, title: "Alpha", created: 1, edited: 1), b = note(2, title: "Beta", created: 2, edited: 2)
        XCTAssertTrue(DashboardSort.title.inOrder(a, b, untitled: untitled))
        XCTAssertFalse(DashboardSort.title.inOrder(b, a, untitled: untitled))
        XCTAssertTrue(DashboardSort.edited.inOrder(b, a, untitled: untitled))
        XCTAssertFalse(DashboardSort.edited.inOrder(a, a, untitled: untitled), "a note never comes before itself")
    }

    func testEveryOptionHasALabelInEveryLanguage() {
        for language in AppLanguage.allCases {
            let labels = DashboardSort.allCases.map { $0.label(language.strings) }
            XCTAssertEqual(Set(labels).count, DashboardSort.allCases.count)
            XCTAssertFalse(labels.contains(""))
        }
    }
}

final class ListSelectionTests: XCTestCase {
    /// Rows 1…6 in list order.
    private let order = (1...6).map(uuid)

    func testPlainClickSelectsOnlyThatRow() {
        var sel = ListSelection.only(uuid(1)).toggling(uuid(3), in: order)
        sel = sel.clicking(uuid(5), command: false, shift: false, in: order)
        XCTAssertEqual(sel, ListSelection(focus: uuid(5), picked: [uuid(5)], anchor: uuid(5)))
    }

    func testCommandClickAddsAndRemoves() {
        var sel = ListSelection.only(uuid(2))
        sel = sel.clicking(uuid(4), command: true, shift: false, in: order)
        XCTAssertEqual(sel.all, [uuid(2), uuid(4)])
        XCTAssertEqual(sel.focus, uuid(4))
        XCTAssertEqual(sel.anchor, uuid(4))

        // Removing a row that isn't focused keeps the focus.
        sel = sel.toggling(uuid(6), in: order).toggling(uuid(2), in: order)
        XCTAssertEqual(sel.all, [uuid(4), uuid(6)])
        XCTAssertEqual(sel.focus, uuid(6))
        XCTAssertEqual(sel.anchor, uuid(2), "the last ⌘-clicked row is the anchor, even when it was removed")
    }

    func testRemovingTheFocusedRowMovesTheFocusToTheNearestSelectedRow() {
        let sel = ListSelection(focus: uuid(3), picked: [uuid(1), uuid(3), uuid(5)], anchor: uuid(3))
        XCTAssertEqual(sel.toggling(uuid(3), in: order).focus, uuid(5), "the next selected row below")
        let last = ListSelection(focus: uuid(5), picked: [uuid(1), uuid(5)], anchor: uuid(5))
        XCTAssertEqual(last.toggling(uuid(5), in: order).focus, uuid(1), "else the one above")
    }

    func testTheLastSelectedRowCannotBeCommandClickedAway() {
        let sel = ListSelection.only(uuid(2))
        XCTAssertEqual(sel.toggling(uuid(2), in: order), sel)
    }

    func testShiftClickSelectsTheRangeFromTheAnchor() {
        let sel = ListSelection.only(uuid(2)).clicking(uuid(5), command: false, shift: true, in: order)
        XCTAssertEqual(sel.all, Set([2, 3, 4, 5].map(uuid)))
        XCTAssertEqual(sel.focus, uuid(5))
        XCTAssertEqual(sel.anchor, uuid(2), "the anchor stays for the next ⇧-click")

        // Upwards from the same anchor replaces the range rather than adding to it.
        let up = sel.extending(to: uuid(1), in: order)
        XCTAssertEqual(up.all, [uuid(1), uuid(2)])
    }

    func testShiftClickStartsFromTheLastCommandClickedRow() {
        let sel = ListSelection.only(uuid(1)).toggling(uuid(4), in: order).extending(to: uuid(6), in: order)
        XCTAssertEqual(sel.all, Set([4, 5, 6].map(uuid)))
    }

    func testShiftClickFollowsTheCurrentOrder() {
        let resorted = [6, 5, 4, 3, 2, 1].map(uuid)
        let sel = ListSelection.only(uuid(5)).extending(to: uuid(3), in: resorted)
        XCTAssertEqual(sel.all, Set([5, 4, 3].map(uuid)))
    }

    func testShiftClickWithoutAListedAnchorSelectsOnlyTheRow() {
        let sel = ListSelection(focus: uuid(9), picked: [uuid(9)], anchor: uuid(9)).extending(to: uuid(3), in: order)
        XCTAssertEqual(sel, .only(uuid(3)))
    }

    func testArrowsMoveASingleSelection() {
        let sel = ListSelection(focus: uuid(3), picked: [uuid(2), uuid(3)], anchor: uuid(2))
        XCTAssertEqual(sel.moving(by: 1, extend: false, in: order), .only(uuid(4)))
        XCTAssertEqual(ListSelection.only(uuid(6)).moving(by: 1, extend: false, in: order), .only(uuid(6)), "stops at the end")
        XCTAssertEqual(ListSelection.only(uuid(1)).moving(by: -1, extend: false, in: order), .only(uuid(1)), "and at the top")
        // A focus the list doesn't show starts from the top.
        XCTAssertEqual(ListSelection.only(uuid(9)).moving(by: 1, extend: false, in: order), .only(uuid(1)))
    }

    func testShiftArrowsGrowAndShrinkFromTheAnchor() {
        var sel = ListSelection.only(uuid(3))
        sel = sel.moving(by: 1, extend: true, in: order).moving(by: 1, extend: true, in: order)
        XCTAssertEqual(sel.all, Set([3, 4, 5].map(uuid)))
        XCTAssertEqual(sel.focus, uuid(5))
        sel = sel.moving(by: -1, extend: true, in: order)
        XCTAssertEqual(sel.all, Set([3, 4].map(uuid)))
        sel = sel.moving(by: -1, extend: true, in: order).moving(by: -1, extend: true, in: order)
        XCTAssertEqual(sel.all, Set([2, 3].map(uuid)), "past the anchor it grows the other way")
    }

    func testSelectAllPicksEveryListedRowAndKeepsTheFocus() {
        let sel = ListSelection.only(uuid(4)).selectingAll(order)
        XCTAssertEqual(sel.all, Set(order))
        XCTAssertEqual(sel.focus, uuid(4))
        XCTAssertEqual(ListSelection.only(uuid(9)).selectingAll(order).focus, uuid(1))
        XCTAssertEqual(ListSelection.only(uuid(4)).selectingAll([]), .only(uuid(4)))
    }

    func testPruningForgetsRowsThatAreGone() {
        let sel = ListSelection(focus: uuid(3), picked: [uuid(1), uuid(3), uuid(5)], anchor: uuid(1))
        let kept = sel.pruned(to: [uuid(3), uuid(5)])
        XCTAssertEqual(kept, ListSelection(focus: uuid(3), picked: [uuid(3), uuid(5)], anchor: nil))
        let lost = sel.pruned(to: [uuid(5)])
        XCTAssertNil(lost.focus)
        XCTAssertEqual(lost.picked, [uuid(5)])
    }

    func testRepairKeepsTheFocusOnAListedRow() {
        let listed = ListSelection(focus: uuid(3), picked: [uuid(3), uuid(5)], anchor: uuid(3))
        XCTAssertEqual(listed.repaired(in: order), listed)
        // The focus went away: the first listed row still picked takes over.
        let gone = ListSelection(focus: nil, picked: [uuid(5), uuid(2)], anchor: nil)
        XCTAssertEqual(gone.repaired(in: order).focus, uuid(2))
        XCTAssertEqual(gone.repaired(in: order).all, [uuid(2), uuid(5)])
        // Nothing listed is picked: the first row, alone.
        XCTAssertEqual(ListSelection.only(uuid(9)).repaired(in: order), .only(uuid(1)))
        XCTAssertEqual(ListSelection.only(uuid(9)).repaired(in: []), .only(nil))
    }

    func testDeletingMovesTheFocusPastTheDeletedRows() {
        XCTAssertEqual(ListSelection.neighbour(afterRemoving: [uuid(2)], in: order), uuid(3))
        XCTAssertEqual(ListSelection.neighbour(afterRemoving: [uuid(6)], in: order), uuid(5), "the last row falls back to the one above")
        XCTAssertEqual(ListSelection.neighbour(afterRemoving: [uuid(2), uuid(3), uuid(4)], in: order), uuid(5))
        XCTAssertEqual(ListSelection.neighbour(afterRemoving: [uuid(2), uuid(5)], in: order), uuid(3))
        XCTAssertEqual(ListSelection.neighbour(afterRemoving: [uuid(5), uuid(6)], in: order), uuid(4))
        XCTAssertNil(ListSelection.neighbour(afterRemoving: Set(order), in: order))
        XCTAssertNil(ListSelection.neighbour(afterRemoving: [uuid(9)], in: order), "nothing listed was deleted")
    }
}

/// A scratch folder per test, removed afterwards.
private func dashboardScratchFolder() -> URL {
    let dir = FileManager.default.temporaryDirectory.appendingPathComponent("sticco-dashboard-tests-\(UUID().uuidString)", isDirectory: true)
    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    return dir
}

@MainActor
final class MultiTrashTests: XCTestCase {
    func testSeveralNotesGoToTrashAndComeBackTogether() {
        let dir = dashboardScratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let a = store.createNote(), b = store.createNote(), c = store.createNote()
        store.update(a.id) { $0.title = "A"; $0.isOpen = true }
        store.update(b.id) { $0.title = "B"; $0.isOpen = false }
        store.update(c.id) { $0.title = "C"; $0.isOpen = true }

        store.moveToTrash([a.id, b.id])
        XCTAssertNil(store.note(a.id))
        XCTAssertNil(store.note(b.id))
        XCTAssertNotNil(store.note(c.id))
        XCTAssertEqual(Set(store.trash.prefix(2).map(\.id)), [a.id, b.id])
        XCTAssertTrue(store.trash.allSatisfy { $0.deletedAt != nil && !$0.isOpen })

        // Undo reopens only the one that was on the desktop.
        store.restore([a.id, b.id], reopen: [a.id])
        XCTAssertTrue(store.trash.isEmpty)
        XCTAssertEqual(store.note(a.id)?.isOpen, true)
        XCTAssertEqual(store.note(b.id)?.isOpen, false)
        XCTAssertNil(store.note(a.id)?.deletedAt)
        XCTAssertEqual(store.note(b.id)?.title, "B")
    }

    func testUnknownIdsChangeNothing() {
        let dir = dashboardScratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let before = store.notes
        store.moveToTrash([UUID()])
        store.restore([UUID()])
        XCTAssertEqual(store.notes, before)
        XCTAssertTrue(store.trash.isEmpty)
    }

    func testSingleNoteRestoreStillReopensOnRequest() {
        let dir = dashboardScratchFolder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = NoteStore(directory: dir)
        let note = store.createNote()
        store.update(note.id) { $0.title = "Back on the desktop" }
        store.moveToTrash(note.id)
        store.restore(note.id, reopen: true)
        XCTAssertEqual(store.note(note.id)?.isOpen, true)
    }
}
