import SwiftUI

/// Lets menus open the dashboard on a settings pane.
@MainActor
final class DashboardRouter: ObservableObject {
    static let shared = DashboardRouter()
    @Published var settingsPane: SettingsPane?
    /// Set by the Search Notes menu command; the dashboard focuses its search field and clears it.
    @Published var searchRequested = false
    /// Set after an import; the dashboard switches to this filter so the new notes are in view.
    @Published var filterRequest: DashboardFilter?
    /// The notes a delete just moved to Recently Deleted; the dashboard offers to undo it for a few seconds.
    @Published var lastDeleted: [UUID] = []
    /// Those whose stickies were on the desktop, so Undo can put them back.
    var lastDeletedOpen: Set<UUID> = []
}

enum DashboardFilter: Hashable {
    case all, desktop, alarm, trash, stage(String), color(NoteColor)
}

/// How the note list and the board columns are ordered. Recently Deleted keeps its own order.
enum DashboardSort: String, CaseIterable {
    case edited, created, title

    func label(_ s: Strings) -> String {
        switch self {
        case .edited: s.sortEdited
        case .created: s.sortCreated
        case .title: s.sortTitle
        }
    }

    /// What a note goes by when sorted by title: its title, else its first line of text, else "Untitled".
    static func displayTitle(_ note: Note, untitled: String) -> String {
        let title = note.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !title.isEmpty { return title }
        return note.lines.lazy.map { $0.text.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } ?? untitled
    }

    /// True when `a` comes before `b`. Ties fall back to the newest created, then the id, so the order never flickers.
    func inOrder(_ a: Note, _ b: Note, untitled: String) -> Bool {
        inOrder(a, b, titles: self == .title ? (Self.displayTitle(a, untitled: untitled), Self.displayTitle(b, untitled: untitled)) : ("", ""))
    }

    /// The board keeps the order it was given when it appeared, so a card doesn't jump under the pointer when one of its
    /// boxes is ticked. Notes the order doesn't know yet (new ones) come first, in the order they arrive.
    static func keeping(_ order: [UUID], _ notes: [Note]) -> [Note] {
        let rank = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let known = notes.filter { rank[$0.id] != nil }.sorted { rank[$0.id]! < rank[$1.id]! }
        return notes.filter { rank[$0.id] == nil } + known
    }

    func sorted(_ notes: [Note], untitled: String) -> [Note] {
        // Titles are worked out once per note rather than once per comparison.
        let keyed = notes.map { ($0, self == .title ? Self.displayTitle($0, untitled: untitled) : "") }
        return keyed.sorted { inOrder($0.0, $1.0, titles: ($0.1, $1.1)) }.map(\.0)
    }

    private func inOrder(_ a: Note, _ b: Note, titles: (String, String)) -> Bool {
        switch self {
        case .edited:
            if a.updatedAt != b.updatedAt { return a.updatedAt > b.updatedAt }
        case .created:
            break
        case .title:
            let order = titles.0.localizedStandardCompare(titles.1)
            if order != .orderedSame { return order == .orderedAscending }
        }
        if a.createdAt != b.createdAt { return a.createdAt > b.createdAt }
        return a.id.uuidString > b.id.uuidString
    }
}

/// The note list's selection: the focused row (keyboard moves, the single-note inspector), the rows picked with it,
/// and the anchor that ⇧-click and ⇧-arrow extend from. Plain values, so the click and key rules can be tested.
struct ListSelection: Equatable {
    var focus: UUID?
    var picked: Set<UUID> = []
    var anchor: UUID?

    /// Every selected row; the focused one is always among them.
    var all: Set<UUID> { focus.map { picked.union([$0]) } ?? picked }

    /// A plain click or arrow key: only this row.
    static func only(_ id: UUID?) -> ListSelection {
        ListSelection(focus: id, picked: id.map { [$0] } ?? [], anchor: id)
    }

    /// ⌘ adds or removes the row, ⇧ picks the range from the anchor, a plain click picks only it.
    func clicking(_ id: UUID, command: Bool, shift: Bool, in order: [UUID]) -> ListSelection {
        if command { return toggling(id, in: order) }
        if shift { return extending(to: id, in: order) }
        return .only(id)
    }

    /// ⌘-click. The last selected row stays selected, so there is always a note to show.
    func toggling(_ id: UUID, in order: [UUID]) -> ListSelection {
        var rows = all
        guard rows.contains(id) else {
            rows.insert(id)
            return ListSelection(focus: id, picked: rows, anchor: id)
        }
        guard rows.count > 1 else { return self }
        rows.remove(id)
        var next = focus
        if focus == id || focus == nil {
            // The focus moves to the nearest row still selected, below first.
            let i = order.firstIndex(of: id) ?? order.count
            next = order[i...].first(where: rows.contains) ?? order[..<i].last(where: rows.contains) ?? rows.first
        }
        return ListSelection(focus: next, picked: rows, anchor: id)
    }

    /// ⇧-click: every row from the anchor to `id`, in list order. Without a listed anchor it picks only `id`.
    func extending(to id: UUID, in order: [UUID]) -> ListSelection {
        guard let from = anchor ?? focus, let a = order.firstIndex(of: from), let b = order.firstIndex(of: id) else {
            return .only(id)
        }
        return ListSelection(focus: id, picked: Set(order[min(a, b)...max(a, b)]), anchor: from)
    }

    /// ↑/↓ move a single selection one row; with ⇧ they grow or shrink the range from the anchor.
    func moving(by step: Int, extend: Bool, in order: [UUID]) -> ListSelection {
        guard !order.isEmpty else { return self }
        let i = focus.flatMap { order.firstIndex(of: $0) } ?? -1
        let target = order[min(max(i + step, 0), order.count - 1)]
        return extend ? extending(to: target, in: order) : .only(target)
    }

    /// ⌘A: every listed row. The focus stays where it is when it is listed.
    func selectingAll(_ order: [UUID]) -> ListSelection {
        guard let first = order.first else { return self }
        let f = focus.flatMap { order.contains($0) ? $0 : nil } ?? first
        return ListSelection(focus: f, picked: Set(order), anchor: f)
    }

    /// Forgets rows that are gone (or no longer listed). A focus that is dropped is left for `repaired(in:)` to replace.
    func pruned(to ids: Set<UUID>) -> ListSelection {
        ListSelection(focus: focus.flatMap { ids.contains($0) ? $0 : nil },
                      picked: picked.intersection(ids),
                      anchor: anchor.flatMap { ids.contains($0) ? $0 : nil })
    }

    /// Keeps the focus on a listed row: the first listed row that is still picked, else the first row.
    func repaired(in order: [UUID]) -> ListSelection {
        if let f = focus, order.contains(f) { return self }
        if let f = order.first(where: picked.contains) { return ListSelection(focus: f, picked: picked, anchor: anchor ?? f) }
        return .only(order.first)
    }

    /// Where the focus goes when `removed` rows are deleted: the first row after them that stays, else the last one before.
    static func neighbour(afterRemoving removed: Set<UUID>, in order: [UUID]) -> UUID? {
        guard let i = order.firstIndex(where: removed.contains) else { return nil }
        return order[i...].first { !removed.contains($0) } ?? order[..<i].last
    }
}

/// Three columns, as in design B: sidebar filters · note list · inspector. Board mode swaps list + inspector for stage columns.
struct DashboardView: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.colorScheme) private var scheme
    @State private var filter: DashboardFilter = .all
    @State private var query = ""
    @State private var selection = ListSelection()
    /// The board column a dragged card is hovering over.
    @State private var dropStage: String?
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @AppStorage("dashboardBoard") private var storedBoardMode = false
    @AppStorage("dashboardSort") private var sort: DashboardSort = .edited
    /// The board's order, taken when it appears or the sort, filter or search changes, not on every edit.
    @State private var boardOrder: [UUID] = []
    @ObservedObject private var router = DashboardRouter.shared
    /// Snapshots force a view mode without touching the saved preference.
    private let boardOverride: Bool?

    init(boardOverride: Bool? = nil) { self.boardOverride = boardOverride }

    private var boardMode: Bool { boardOverride ?? storedBoardMode }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    /// The focused row: the inspector's note and where ↑/↓ start. Setting it selects only that row.
    private var selected: UUID? {
        get { selection.focus }
        nonmutating set { selection = .only(newValue) }
    }

    var body: some View {
        let ctx = ThemeContext(settings: settings, themes: themes, scheme: scheme)
        let chrome = ctx.palette.chrome
        let notes = filtered()
        // A selected note that still exists stays in the inspector even when an edit takes it out of the search
        // or filter; anything else falls back to the first row, so the inspector is never empty beside a list.
        let current = selected.flatMap { store.note($0)?.id } ?? notes.first?.id
        // The rows ⌘- or ⇧-clicked along with it. More than one swaps the inspector for the multi-note panel.
        let chosen = selection.picked.intersection(store.notes.map(\.id)).union(current.map { [$0] } ?? [])
        HStack(spacing: 0) {
            DashboardSidebar(filter: $filter, settingsPane: $router.settingsPane, ctx: ctx)
                .frame(width: 220)
            Divider()
            VStack(spacing: 0) {
                if let pane = router.settingsPane {
                    SettingsPaneView(pane: pane).padding(.top, 20)
                } else {
                    toolbar(ctx, count: filter == .trash ? trashed().count : notes.count)
                    Divider()
                    if filter == .trash {
                        trashList(ctx)
                    } else if boardMode {
                        board(notes, ctx)
                    } else if let current {
                        HStack(spacing: 0) {
                            list(notes, ctx, current, chosen).frame(width: 340)
                            Divider()
                            if chosen.count > 1 {
                                let ids = ordered(chosen)
                                MultiNoteInspector(ids: ids, ctx: ctx) { delete(ids, notes) }
                            } else {
                                NoteInspector(noteID: current, ctx: ctx) { delete([current], notes) }.id(current)
                            }
                        }
                    } else {
                        emptyState(ctx)
                    }
                }
            }
            .background(chrome.window.color)
            .overlay(alignment: .bottom) { undoToast(ctx) }
            .animation(.easeInOut(duration: 0.2), value: router.lastDeleted)
            // The offer expires here, not on the toast, so it also runs out while a settings pane hides the toast.
            .task(id: router.lastDeleted) {
                let ids = router.lastDeleted
                guard !ids.isEmpty else { return }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled, router.lastDeleted == ids { router.lastDeleted = [] }
            }
        }
        .foregroundStyle(chrome.text.color)
        .tint(chrome.accent.color)
        .environment(\.chrome, chrome)
        .environment(\.locale, ctx.language.locale)
        .frame(minWidth: 900, minHeight: 560)
        // A delete made before the dashboard was on screen is old news by now.
        .onAppear { router.lastDeleted = []; repairSelection(); refreshBoardOrder(); takeSearchRequest(); takeFilterRequest() }
        .onChange(of: router.searchRequested) { _, _ in takeSearchRequest() }
        .onChange(of: router.filterRequest) { _, _ in takeFilterRequest() }
        // Another filter starts over with one row; the board shows no selection, so it keeps only the focused note.
        .onChange(of: filter) { _, _ in selection = .only(selected); repairSelection(); refreshBoardOrder() }
        .onChange(of: boardMode) { _, _ in selection = .only(selected); refreshBoardOrder() }
        .onChange(of: sort) { _, _ in refreshBoardOrder() }
        .onChange(of: query) { _, _ in
            refreshBoardOrder()
            selection = selection.pruned(to: Set(filtered().map(\.id)))
            repairSelection()
        }
        // A selected note can disappear by any route: a context menu, the sticky's own menu, closing an empty sticky.
        .onChange(of: store.notes.map(\.id)) { _, ids in
            selection = selection.pruned(to: Set(ids))
            if selected == nil { repairSelection() }
        }
        // With nothing selected the inspector shows the first row; pin that choice so a later edit elsewhere can't swap the note being edited.
        .onChange(of: notes.first?.id) { _, first in if selected == nil { selected = first } }
    }

    // MARK: Selection

    /// Keeps the selection on a listed note. Runs when the filter, the search or the set of notes changes,
    /// never while the inspector edits a note out of the list.
    private func repairSelection() {
        selection = selection.repaired(in: filtered().map(\.id))
    }

    /// The selection as the list order would show it; notes an edit took out of the list come after.
    private func ordered(_ ids: Set<UUID>) -> [UUID] {
        sort.sorted(store.notes.filter { ids.contains($0.id) }, untitled: settings.strings.untitled).map(\.id)
    }

    /// A row click. Read from the event, because a SwiftUI tap doesn't say which modifier keys were held.
    private func click(_ id: UUID, _ notes: [Note], _ current: UUID) {
        let flags = NSEvent.modifierFlags
        // Start from what is on screen: the focus may be a note that is gone, with the first row standing in.
        let base = selection.focus == current ? selection : .only(current)
        selection = base.clicking(id, command: flags.contains(.command), shift: flags.contains(.shift), in: notes.map(\.id))
        listFocused = true
    }

    /// ⌘F arrives from the menu bar; the field takes focus once the toolbar is on screen.
    private func takeSearchRequest() {
        guard router.searchRequested else { return }
        router.searchRequested = false
        DispatchQueue.main.async { searchFocused = true }
    }

    private func refreshBoardOrder() { boardOrder = filtered().map(\.id) }

    private func takeFilterRequest() {
        guard let request = router.filterRequest else { return }
        router.filterRequest = nil
        query = ""
        filter = request
    }

    /// Deleting the selected notes moves the selection to their neighbour instead of jumping to the top of the list.
    private func delete(_ ids: [UUID], _ notes: [Note]) {
        let removed = Set(ids)
        let neighbour = ListSelection.neighbour(afterRemoving: removed, in: notes.map(\.id))
        let current = selected.flatMap { store.note($0)?.id } ?? notes.first?.id
        AppActions.deleteNotes(ids)
        if let current, removed.contains(current), store.note(current) == nil {
            selected = neighbour ?? notes.first { !removed.contains($0.id) }?.id
        }
    }

    /// Several notes at once, from the list's keys, a row's menu or the multi-note panel.
    private func open(_ ids: [UUID]) { for id in ids { NoteWindowManager.shared.open(id) } }

    private var filterColor: NoteColor {
        if case .color(let c) = filter { return c }
        return .yellow
    }

    /// A note created from a stage or color filter starts in it, so it shows up in the list being looked at.
    private func newNote() {
        var stage: String?
        if case .stage(let id) = filter { stage = id }
        let note = store.createNote(stageID: stage, color: filterColor)
        selected = note.id
        NoteWindowManager.shared.open(note.id, focus: true)
    }

    // MARK: Filtering

    static func matches(_ note: Note, _ f: DashboardFilter) -> Bool {
        switch f {
        case .all: true
        case .desktop: note.isOpen
        case .alarm: note.alarm.isOn
        case .trash: false
        case .stage(let id): note.stageID == id
        case .color(let c): note.color == c
        }
    }

    private func filtered() -> [Note] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let found = store.notes
            .filter { Self.matches($0, filter) }
            .filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.body.lowercased().contains(q) }
        return sort.sorted(found, untitled: settings.strings.untitled)
    }

    private func title(_ ctx: ThemeContext) -> String {
        let s = ctx.s
        switch filter {
        case .all: return s.allNotes
        case .desktop: return s.onDesktop
        case .alarm: return s.withAlarm
        case .trash: return s.trash
        case .stage(let id): return ctx.stageName(store.stage(id))
        case .color(let c): return s.colorNames[c] ?? c.rawValue
        }
    }

    // MARK: Toolbar

    private func toolbar(_ ctx: ThemeContext, count: Int) -> some View {
        let s = ctx.s
        let chrome = ctx.palette.chrome
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title(ctx)).font(.system(size: 17, weight: .bold)).lineLimit(1)
                Text("\(count)").font(.system(size: 11)).foregroundStyle(chrome.secondary.color).monospacedDigit()
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(chrome.secondary.color).accessibilityHidden(true)
                TextField(s.search, text: $query).textFieldStyle(.plain)
                    .font(.system(size: NSFont.systemFontSize)).singleLineHeight(.systemFont(ofSize: NSFont.systemFontSize))
                    .focused($searchFocused)
                    // Esc clears the search first; on an empty field it hands the keyboard back to the list.
                    .onExitCommand { if query.isEmpty { listFocused = true } else { query = "" } }
                if !query.isEmpty {
                    Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.plain).foregroundStyle(chrome.secondary.color)
                        .help(s.clearSearch).accessibilityLabel(s.clearSearch)
                }
            }
            .padding(.horizontal, 8).frame(width: 220, height: 28)
            .background(RoundedRectangle(cornerRadius: 7).fill(chrome.card.color))
            // The field is plain, so the ring is drawn here to show where typing goes.
            .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(searchFocused ? chrome.accent.color : chrome.separator.color,
                                                                    lineWidth: searchFocused ? 2 : 1))
            if filter == .trash {
                Button(s.emptyTrash) { AppActions.emptyTrash() }.controlSize(.large).disabled(store.trash.isEmpty || searching)
            } else {
                Menu {
                    Picker(s.sortBy, selection: $sort) {
                        ForEach(DashboardSort.allCases, id: \.self) { Text($0.label(s)).tag($0) }
                    }
                    .pickerStyle(.inline)
                } label: {
                    Image(systemName: "arrow.up.arrow.down")
                }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                .help(s.sortBy).accessibilityLabel(s.sortBy)
                // Large controls are 28pt tall, the same as the search field.
                Picker("\(s.list) / \(s.board)", selection: Binding(get: { boardMode }, set: { storedBoardMode = $0 })) {
                    Image(systemName: "list.bullet").accessibilityLabel(s.list).tag(false)
                    Image(systemName: "rectangle.split.3x1").accessibilityLabel(s.board).tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().controlSize(.large).help("\(s.list) / \(s.board)")
                Button(action: newNote) { Label(s.newNote, systemImage: "square.and.pencil") }
                    .buttonStyle(.borderedProminent).controlSize(.large)
            }
        }
        .padding(.horizontal, 20)
        .frame(height: 58)
        .background(WindowDragArea())
    }

    // MARK: List

    private func list(_ notes: [Note], _ ctx: ThemeContext, _ current: UUID, _ chosen: Set<UUID>) -> some View {
        // Return and Delete act on the selected rows the list shows. The inspector can hold a note the list
        // no longer shows; with nothing else selected they then have no row to act on.
        let targets = notes.map(\.id).filter(chosen.contains)
        return Group {
            if notes.isEmpty {
                Text(searching ? ctx.s.noResults : ctx.s.noNotes).foregroundStyle(ctx.palette.chrome.secondary.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(notes) { note in
                                // A row's menu acts on the whole selection when the row is part of it.
                                let acts = chosen.count > 1 && chosen.contains(note.id) ? targets : [note.id]
                                NoteRow(note: note, ctx: ctx, isSelected: chosen.contains(note.id), actsOn: acts,
                                        select: { click(note.id, notes, current) },
                                        // The stage pill keeps a selection it is part of.
                                        pick: { if !chosen.contains(note.id) { selected = note.id }; listFocused = true },
                                        delete: { delete(acts, notes) })
                                    .id(note.id)
                            }
                        }
                        .padding(8)
                        // A row that moves (the list is sorted by last change) slides instead of jumping.
                        .animation(.easeInOut(duration: 0.2), value: notes.map(\.id))
                    }
                    // `.edit` lets the list take the keyboard without the system-wide "Keyboard navigation" setting.
                    .focusable(true, interactions: .edit)
                    .focused($listFocused)
                    .focusEffectDisabled()
                    // ⇧ grows or shrinks the range from the anchor; the arrows alone move a single selection.
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        let base = selection.focus == current ? selection : .only(current)
                        selection = base.moving(by: press.key == .downArrow ? 1 : -1, extend: press.modifiers.contains(.shift),
                                                in: notes.map(\.id))
                        if let focus = selection.focus { proxy.scrollTo(focus) }
                        return .handled
                    }
                    .onKeyPress(.return) {
                        guard !targets.isEmpty else { return .ignored }
                        open(targets)
                        return .handled
                    }
                    .onDeleteCommand { if !targets.isEmpty { delete(targets, notes) } }
                    // ⌘A arrives as Edit ▸ Select All while the list has the keyboard; the key press covers a menu without it.
                    .onCommand(#selector(NSText.selectAll(_:))) { selection = selection.selectingAll(notes.map(\.id)) }
                    .onKeyPress(keys: ["a"]) { press in
                        guard press.modifiers.contains(.command) else { return .ignored }
                        selection = selection.selectingAll(notes.map(\.id))
                        return .handled
                    }
                }
            }
        }
    }

    /// One centered message when there is nothing to list and nothing to inspect.
    private func emptyState(_ ctx: ThemeContext) -> some View {
        VStack(spacing: 14) {
            VStack(spacing: 10) {
                Image(systemName: searching ? "magnifyingglass" : "note.text").font(.system(size: 34)).accessibilityHidden(true)
                Text(searching ? ctx.s.noResults : ctx.s.noNotes)
            }
            .foregroundStyle(ctx.palette.chrome.secondary.color)
            if !searching { Button(ctx.s.newNote, action: newNote).buttonStyle(.bordered) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: Recently Deleted

    private func trashed() -> [Note] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        return store.trash.filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.body.lowercased().contains(q) }
    }

    private func trashList(_ ctx: ThemeContext) -> some View {
        let s = ctx.s
        let chrome = ctx.palette.chrome
        let items = trashed()
        return Group {
            if items.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: searching ? "magnifyingglass" : "trash").font(.system(size: 34)).accessibilityHidden(true)
                    Text(searching ? s.noResults : s.trashEmpty)
                }
                .foregroundStyle(chrome.secondary.color)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(s.trashHint(NoteStore.trashDays)).font(.system(size: 11)).foregroundStyle(chrome.secondary.color)
                            .padding(.bottom, 4)
                        ForEach(items) { TrashRow(note: $0, ctx: ctx) }
                    }
                    .padding(20)
                    .frame(maxWidth: 760, alignment: .leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
    }

    /// After a delete: says where the note went and offers the way back for a few seconds.
    @ViewBuilder
    private func undoToast(_ ctx: ThemeContext) -> some View {
        let chrome = ctx.palette.chrome
        // Only what is still in Recently Deleted can come back.
        let ids = router.lastDeleted.filter { id in store.trash.contains { $0.id == id } }
        if !ids.isEmpty, router.settingsPane == nil {
            HStack(spacing: 14) {
                Label(ids.count == 1 ? ctx.s.movedToTrash : ctx.s.movedToTrash(ids.count), systemImage: "trash")
                Button(ctx.s.undo) {
                    store.restore(ids, reopen: router.lastDeletedOpen)
                    selection = ListSelection(focus: ids.first, picked: Set(ids), anchor: ids.first)
                    router.lastDeleted = []
                }
                .buttonStyle(.plain).foregroundStyle(chrome.accent.color).fontWeight(.semibold)
            }
            .font(.system(size: 12))
            .padding(.horizontal, 14).padding(.vertical, 9)
            .background(Capsule().fill(chrome.card.color).shadow(color: .black.opacity(0.2), radius: 8, y: 2))
            .overlay(Capsule().strokeBorder(chrome.separator.color))
            .padding(.bottom, 18)
            .transition(.move(edge: .bottom).combined(with: .opacity))
        }
    }

    // MARK: Board

    private func board(_ notes: [Note], _ ctx: ThemeContext) -> some View {
        let chrome = ctx.palette.chrome
        return GeometryReader { geo in
            // Columns share the width, so every stage is visible at the minimum window size and they grow on wide ones.
            let count = CGFloat(max(store.stages.count, 1))
            let width = min(340, max(200, ((geo.size.width - 40 - 16 * (count - 1)) / count).rounded(.down)))
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 16) {
                    ForEach(store.stages) { stage in
                        // In the chosen sort order as of when the board appeared, so ticking a box never moves the card.
                        let column = DashboardSort.keeping(boardOrder, notes).filter { $0.stageID == stage.id }
                        VStack(alignment: .leading, spacing: 10) {
                            HStack(spacing: 8) {
                                Circle().fill(ctx.palette.stage(stage)).frame(width: 9, height: 9)
                                Text(ctx.stageName(stage)).font(.headline).lineLimit(1)
                                Text("\(column.count)").foregroundStyle(chrome.secondary.color).monospacedDigit()
                                Spacer()
                                Button { store.createNote(stageID: stage.id, color: filterColor) } label: {
                                    Image(systemName: "plus").frame(width: 24, height: 24).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).help(ctx.s.newNote)
                                .accessibilityLabel("\(ctx.s.newNote): \(ctx.stageName(stage))")
                            }
                            if column.isEmpty {
                                // An empty stage still shows where a card can be dropped.
                                RoundedRectangle(cornerRadius: 10)
                                    .strokeBorder(chrome.separator.color, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                                    .frame(height: 64).padding(.trailing, 6)
                                Spacer(minLength: 0)
                            } else {
                                ScrollView {
                                    LazyVStack(spacing: 12) { ForEach(column) { NoteCard(note: $0, ctx: ctx) } }
                                        .padding(.bottom, 12).padding(.trailing, 6)
                                        .animation(.easeInOut(duration: 0.2), value: column.map(\.id))
                                }
                            }
                        }
                        .frame(width: width)
                        .contentShape(Rectangle())
                        // Drawn outside the layout, so marking the drop target never changes the card width.
                        .background(RoundedRectangle(cornerRadius: 12).fill(chrome.accent.color.opacity(0.1))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(chrome.accent.color, lineWidth: 2))
                            .padding(-8).opacity(dropStage == stage.id ? 1 : 0))
                        .dropDestination(for: String.self) { items, _ in
                            dropStage = nil
                            let ids = items.compactMap(UUID.init(uuidString:))
                            for id in ids { store.update(id) { $0.stageID = stage.id } }
                            return !ids.isEmpty
                        } isTargeted: { hit in
                            if hit { dropStage = stage.id } else if dropStage == stage.id { dropStage = nil }
                        }
                    }
                }
                .padding(20)
            }
        }
    }
}

// MARK: - Sidebar

private struct DashboardSidebar: View {
    @Binding var filter: DashboardFilter
    @Binding var settingsPane: SettingsPane?
    let ctx: ThemeContext
    @ObservedObject private var updates = UpdateChecker.shared
    @EnvironmentObject var store: NoteStore

    var body: some View {
        let s = ctx.s
        let chrome = ctx.palette.chrome
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 2) {
                    row(.all, s.allNotes) { Image(systemName: "tray.full") }
                    row(.desktop, s.onDesktop) { Image(systemName: "macwindow.on.rectangle") }
                    row(.alarm, s.withAlarm) { Image(systemName: "bell") }
                    row(.trash, s.trash, count: store.trash.count) { Image(systemName: "trash") }
                    header(s.stages)
                    ForEach(store.stages) { st in
                        row(.stage(st.id), ctx.stageName(st)) { Circle().fill(ctx.palette.stage(st)).frame(width: 8, height: 8) }
                    }
                    header(s.colors)
                    ForEach(NoteColor.allCases) { c in
                        let colors = ctx.palette.note(c)
                        row(.color(c), s.colorNames[c] ?? c.rawValue) {
                            RoundedRectangle(cornerRadius: 3).fill((colors.swatch ?? colors.bg).opaque).frame(width: 12, height: 12)
                                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(chrome.separator.color))
                        }
                    }
                }
                .padding(.horizontal, 10).padding(.top, 44).padding(.bottom, 8)
            }
            // Settings stay pinned under the filters, so adding stages or shrinking the window can't scroll them away.
            Divider().opacity(0.5)
            VStack(alignment: .leading, spacing: 2) {
                header(s.settings).padding(.top, -8)
                ForEach(SettingsPane.allCases) { settingsRow($0) }
            }
            .padding(.horizontal, 10).padding(.bottom, 8)
            if let release = updates.latest {
                Divider().opacity(0.5)
                Link(destination: release.url) {
                    Label(s.updateAvailable(release.version), systemImage: "arrow.down.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .environment(\.openURL, AppActions.openUpdate)
                .padding(12)
            }
        }
        .foregroundStyle(chrome.text.color)
        .background {
            if ctx.style.material == .glass { VisualEffectBlur(material: .sidebar) } else { chrome.sidebar.color }
        }
    }

    private func settingsRow(_ p: SettingsPane) -> some View {
        Button { settingsPane = p } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 5).fill(p.tint).frame(width: 18, height: 18)
                    .overlay(Image(systemName: p.icon).font(.system(size: 9, weight: .semibold)).foregroundStyle(.white))
                Text(p.title(ctx.s)).lineLimit(1)
                Spacer(minLength: 4)
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(settingsPane == p ? ctx.palette.chrome.selection.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(settingsPane == p ? .isSelected : [])
    }

    private func header(_ title: String) -> some View {
        Text(title).font(.system(size: 11, weight: .semibold)).foregroundStyle(ctx.palette.chrome.secondary.color)
            .padding(.horizontal, 8).padding(.top, 16).padding(.bottom, 4)
    }

    private func row<Icon: View>(_ f: DashboardFilter, _ title: String, count: Int? = nil, @ViewBuilder icon: () -> Icon) -> some View {
        let count = count ?? store.notes.filter { DashboardView.matches($0, f) }.count
        let on = settingsPane == nil && filter == f
        return Button { filter = f; settingsPane = nil } label: {
            HStack(spacing: 8) {
                icon().frame(width: 18)
                Text(title).lineLimit(1)
                Spacer(minLength: 4)
                Text("\(count)").foregroundStyle(ctx.palette.chrome.secondary.color).monospacedDigit()
            }
            .font(.system(size: 13))
            .padding(.horizontal, 8).frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 6).fill(on ? ctx.palette.chrome.selection.color : .clear))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private extension View {
    /// SwiftUI now and then sizes a plain TextField with another field's cached height (a sticky's title, in another window).
    /// One line of the font is reserved, and top alignment keeps the text in place when the field comes out too tall.
    func singleLineHeight(_ font: NSFont) -> some View {
        frame(height: NSLayoutManager().defaultLineHeight(for: font), alignment: .top)
    }
}

/// The inspector's title. An AppKit field, because SwiftUI now and then lays a plain TextField out with another
/// field's height (the search field's), which cut the title in half; framing the SwiftUI field does not resize the NSTextField inside it.
struct TitleField: NSViewRepresentable {
    let placeholder: String
    @Binding var text: String
    let font: NSFont
    let color: NSColor
    let accent: NSColor

    /// Gives the field editor the theme's accent for the caret and selection, as SwiftUI's own fields get from `.tint`.
    final class Cell: NSTextFieldCell {
        var accent: NSColor?
        override func setUpFieldEditorAttributes(_ textObj: NSText) -> NSText {
            let editor = super.setUpFieldEditorAttributes(textObj)
            if let view = editor as? NSTextView, let accent {
                view.insertionPointColor = accent
                view.selectedTextAttributes = [.backgroundColor: accent.withAlphaComponent(0.3)]
            }
            return editor
        }
    }

    final class Field: NSTextField {
        override class var cellClass: AnyClass? { get { Cell.self } set {} }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var parent: TitleField
        init(_ parent: TitleField) { self.parent = parent }
        func controlTextDidChange(_ note: Notification) {
            if let field = note.object as? NSTextField { parent.text = field.stringValue }
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSTextField {
        let field = Field()
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        // One line that scrolls while editing and clips when idle: the cell setup of SwiftUI's plain field.
        field.cell?.isScrollable = true
        field.delegate = context.coordinator
        field.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        return field
    }

    func updateNSView(_ field: NSTextField, context: Context) {
        context.coordinator.parent = self
        // Never replace the text under a Korean/Japanese composition.
        let composing = (field.currentEditor() as? NSTextView)?.hasMarkedText() ?? false
        if !composing, field.stringValue != text { field.stringValue = text }
        if field.placeholderString != placeholder {
            field.placeholderString = placeholder
            field.setAccessibilityLabel(placeholder)
        }
        if field.font != font { field.font = font }
        if field.textColor != color { field.textColor = color }
        (field.cell as? Cell)?.accent = accent
    }
}

/// A note's alarm in a row or card. Re-checked every minute so a one-off alarm that has passed is struck out, as on the sticky.
private struct AlarmBadge: View {
    let alarm: Alarm
    let language: AppLanguage

    var body: some View {
        TimelineView(.everyMinute) { _ in
            let text = AlarmText.label(alarm, language)
            let passed = alarm.isExpired
            Label { Text(text).strikethrough(passed) } icon: { Image(systemName: passed ? "bell.slash" : "bell.fill") }
                .lineLimit(1)
                .help(passed ? "\(text) – \(language.strings.alarmPassed)" : text)
        }
    }
}

// MARK: - Rows, cards, inspector

/// One note in Recently Deleted: what it was, when it went, and the two ways out.
private struct TrashRow: View {
    let note: Note
    let ctx: ThemeContext
    @EnvironmentObject var store: NoteStore

    var body: some View {
        let chrome = ctx.palette.chrome
        let colors = ctx.palette.note(note.color)
        HStack(spacing: 10) {
            Circle().fill((colors.swatch ?? colors.bg).opaque).frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(chrome.separator.color))
            VStack(alignment: .leading, spacing: 3) {
                Text(note.title.isEmpty ? ctx.s.untitled : note.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                Text(note.lines.first(where: { !$0.text.isEmpty })?.text ?? " ")
                    .font(.system(size: 12)).foregroundStyle(chrome.secondary.color).lineLimit(1)
            }
            Spacer(minLength: 12)
            if let deleted = note.deletedAt {
                // Like the list rows: "now" for the first minute, then refreshed every minute.
                TimelineView(.everyMinute) { _ in
                    let now = Date()
                    Label { Text(now.timeIntervalSince(deleted) < 60 ? now : deleted, format: .relative(presentation: .named)) }
                        icon: { Image(systemName: "trash") }
                        .font(.system(size: 11)).foregroundStyle(chrome.secondary.color).lineLimit(1).fixedSize()
                }
            }
            Button(ctx.s.restore) { store.restore(note.id) }
            Button(role: .destructive) { AppActions.deleteForever(note.id) } label: { Image(systemName: "xmark") }
                .help(ctx.s.deleteForever).accessibilityLabel(ctx.s.deleteForever)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(RoundedRectangle(cornerRadius: 8).fill(chrome.card.color))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(chrome.separator.color))
        .contextMenu {
            Button(ctx.s.restore) { store.restore(note.id) }
            Button(ctx.s.deleteForever, role: .destructive) { AppActions.deleteForever(note.id) }
        }
    }
}

/// Shared context menu + double-click for a note in the dashboard.
private struct NoteActions: ViewModifier {
    let note: Note
    let ctx: ThemeContext
    /// The notes the menu acts on: this one, or the list's whole selection when the row is part of it.
    var ids: [UUID]? = nil
    /// The list deletes through the dashboard so its selection can follow; cards just ask and delete.
    let delete: () -> Void
    @EnvironmentObject var store: NoteStore

    func body(content: Content) -> some View {
        let s = ctx.s
        let ids = ids ?? [note.id]
        let many = ids.count > 1
        let open = ids.filter { store.note($0)?.isOpen == true }
        content
            .simultaneousGesture(TapGesture(count: 2).onEnded { NoteWindowManager.shared.open(note.id) })
            .contextMenu {
                Button(many ? s.openAsStickies : s.openAsSticky) { for id in ids { NoteWindowManager.shared.open(id) } }
                if !open.isEmpty {
                    Button(many ? s.closeStickies : s.closeSticky) { for id in open { NoteWindowManager.shared.close(id) } }
                }
                Menu(s.stage) {
                    ForEach(store.stages) { st in Button(ctx.stageName(st)) { for id in ids { store.update(id) { $0.stageID = st.id } } } }
                }
                Menu(s.color) {
                    ForEach(NoteColor.allCases) { c in Button(s.colorNames[c] ?? c.rawValue) { for id in ids { store.update(id) { $0.color = c } } } }
                }
                Divider()
                Button(many ? s.deleteNotes(ids.count) : s.delete, role: .destructive, action: delete)
            }
    }
}

private struct NoteRow: View {
    let note: Note
    let ctx: ThemeContext
    let isSelected: Bool
    /// What the row's menu acts on.
    let actsOn: [UUID]
    let select: () -> Void
    /// For the stage pill: selects the row unless it is already part of the selection.
    let pick: () -> Void
    let delete: () -> Void
    @EnvironmentObject var store: NoteStore

    var body: some View {
        let chrome = ctx.palette.chrome
        let colors = ctx.palette.note(note.color)
        let stage = store.stage(note.stageID)
        let progress = note.checklist
        let title = note.title.isEmpty ? ctx.s.untitled : note.title
        HStack(alignment: .top, spacing: 10) {
            Circle().fill((colors.swatch ?? colors.bg).opaque).frame(width: 10, height: 10)
                .overlay(Circle().strokeBorder(chrome.separator.color)).padding(.top, 4)
            VStack(alignment: .leading, spacing: 4) {
                // Refreshed once a minute so the age stays true; the first minute reads "now" instead of counting seconds.
                TimelineView(.everyMinute) { _ in
                    let now = Date()
                    HStack(alignment: .firstTextBaseline) {
                        Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text(now.timeIntervalSince(note.updatedAt) < 60 ? now : note.updatedAt, format: .relative(presentation: .named))
                            .font(.system(size: 11)).foregroundStyle(chrome.secondary.color).lineLimit(1)
                    }
                }
                Text(note.lines.first(where: { !$0.text.isEmpty })?.text ?? " ")
                    .font(.system(size: 12)).foregroundStyle(chrome.secondary.color).lineLimit(1)
                HStack(spacing: 8) {
                    // Selecting first keeps the inspector on the note whose stage just changed, even as the row re-sorts.
                    Button { pick(); store.cycleStage(note.id) } label: {
                        StageBadge(style: .pill, label: ctx.stageName(stage), color: ctx.palette.stage(stage), ink: chrome.text.color,
                                   index: store.stages.firstIndex(of: stage) ?? 0, count: store.stages.count)
                    }
                    .buttonStyle(.plain).fixedSize().help(ctx.s.stage)
                    if progress.total > 0 { Text("\(progress.done)/\(progress.total)").monospacedDigit() }
                    if note.alarm.isOn { AlarmBadge(alarm: note.alarm, language: ctx.language) }
                    Spacer(minLength: 0)
                    if note.isOpen { Image(systemName: "macwindow").help(ctx.s.onDesktop).accessibilityLabel(ctx.s.onDesktop) }
                }
                .font(.system(size: 11)).foregroundStyle(chrome.secondary.color)
            }
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 8).fill(isSelected ? chrome.selection.color : .clear))
        .contentShape(Rectangle())
        .onTapGesture(perform: select)
        .modifier(NoteActions(note: note, ctx: ctx, ids: actsOn, delete: delete))
        // VoiceOver gets the row as a group that knows it is selected; the stage pill inside stays its own button.
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityAction(.default, select)
    }
}

struct NoteCard: View {
    let note: Note
    let ctx: ThemeContext
    @EnvironmentObject var store: NoteStore

    var body: some View {
        var st = ctx.style
        st.material = .solid
        let colors = ctx.palette.note(note.color)
        let ink = colors.ink.color
        let stage = store.stage(note.stageID)
        let progress = note.checklist
        let preview = note.lines.prefix(4).map { l -> String in
            switch l.kind { case .check(let d): return (d ? "[x] " : "[ ] ") + l.text; case .bullet: return "- " + l.text; case .text: return l.text }
        }.joined(separator: "\n")
        let title = Text(note.title.isEmpty ? ctx.s.untitled : note.title).font(ctx.font(st.titleSize - 2, .bold))
        let badge = Button { store.cycleStage(note.id) } label: {
            StageBadge(style: st.stage, label: ctx.stageName(stage), color: ctx.palette.stage(stage), ink: ink,
                       index: store.stages.firstIndex(of: stage) ?? 0, count: store.stages.count)
        }
        .buttonStyle(.plain)
        // Themes with a bar titlebar (Ink) keep the note color in a chip, which the card would otherwise lose.
        let chip = Group {
            if st.titlebar == .bar {
                Rectangle().fill((colors.swatch ?? colors.bg).opaque).frame(width: 9, height: 9)
                    .overlay(Rectangle().strokeBorder(ink, lineWidth: 1))
            }
        }
        let count = Group {
            if progress.total > 0 {
                Text("\(progress.done)/\(progress.total)").monospacedDigit().fixedSize()
                    .help(ctx.s.progress(progress.done, progress.total))
                    .accessibilityLabel(ctx.s.progress(progress.done, progress.total))
            }
        }
        return VStack(alignment: .leading, spacing: 8) {
            // Side by side while the whole title fits on one line; otherwise the badge drops below so no word is broken.
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline) { title.lineLimit(1).fixedSize(); Spacer(minLength: 6); badge.fixedSize() }
                // Stacked, a long stage name shrinks and then truncates rather than making the card wider than its column.
                VStack(alignment: .leading, spacing: 6) { title.lineLimit(2).fixedSize(horizontal: false, vertical: true); badge.minimumScaleFactor(0.85) }
            }
            NoteLinesView(note: Note(body: preview), ctx: ctx, ink: ink) { line in store.toggleCheck(note.id, line: line) }
            HStack(spacing: 0) {
                if note.alarm.isOn {
                    let bell = AlarmBadge(alarm: note.alarm, language: ctx.language)
                    // The count gives way before the alarm time does; the time is cut only when nothing else is left.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 8) { chip; count; bell.fixedSize() }
                        HStack(spacing: 8) { chip; bell.fixedSize() }
                        HStack(spacing: 8) { chip; bell }
                    }
                } else {
                    HStack(spacing: 8) { chip; count }
                }
                Spacer(minLength: 4)
                Button { note.isOpen ? NoteWindowManager.shared.close(note.id) : NoteWindowManager.shared.open(note.id) } label: {
                    Image(systemName: note.isOpen ? "macwindow" : "macwindow.badge.plus")
                        .frame(width: 22, height: 20, alignment: .trailing).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(note.isOpen ? ctx.s.closeSticky : ctx.s.openAsSticky)
                .accessibilityLabel(note.isOpen ? ctx.s.closeSticky : ctx.s.openAsSticky)
            }
            .font(.system(size: 11, weight: .medium)).opacity(0.8)
        }
        .foregroundStyle(ink)
        .padding(14)
        .background(NoteBackground(style: st, colors: NoteColors(bg: HexColor(String(colors.bg.hex.prefix(7))), ink: colors.ink, swatch: colors.swatch)))
        .padding(NoteBackground.insets(st))
        .contentShape(Rectangle())
        .draggable(note.id.uuidString)
        .modifier(NoteActions(note: note, ctx: ctx) { AppActions.deleteNote(note.id) })
    }
}

/// Right column: edit everything about the selected note.
private struct NoteInspector: View {
    let noteID: UUID
    let ctx: ThemeContext
    let delete: () -> Void
    @EnvironmentObject var store: NoteStore
    @State private var editingText = false
    @ObservedObject private var alarms = AlarmScheduler.shared

    var body: some View {
        let s = ctx.s
        let chrome = ctx.palette.chrome
        let note = store.note(noteID) ?? Note()
        var cardStyle = ctx.style
        cardStyle.material = .solid
        let colors = ctx.palette.note(note.color)
        let progress = note.checklist
        let oneOff = note.alarm.repeatRule == .never
        let stagePicker = Picker(s.stage, selection: bind(\.stageID)) {
            ForEach(store.stages) { Text(ctx.stageName($0)).tag($0.id) }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                let titleFont = FontKit.nsFont(theme: ctx.fontThemeID, size: 22, weight: .bold, language: ctx.language)
                TitleField(placeholder: s.titlePlaceholder, text: bind(\.title), font: titleFont, color: NSColor(chrome.text.color),
                           accent: NSColor(chrome.accent.color))
                    .frame(height: NSLayoutManager().defaultLineHeight(for: titleFont))

                // Segments while they fit; more or longer stage names fall back to a pop-up instead of overflowing.
                ViewThatFits(in: .horizontal) {
                    stagePicker.pickerStyle(.segmented).labelsHidden()
                    stagePicker.pickerStyle(.menu)
                }

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        if progress.total > 0 {
                            Text(s.progress(progress.done, progress.total)).font(.system(size: 11)).foregroundStyle(chrome.secondary.color)
                        }
                        Spacer()
                        // An icon, because the word "Done" would sit right under the "Done" stage.
                        Button { editingText.toggle() } label: {
                            Label(editingText ? s.done : s.edit, systemImage: editingText ? "checkmark.circle.fill" : "pencil")
                                .labelStyle(.iconOnly).font(.system(size: 13, weight: .semibold))
                                .frame(width: 24, height: 20, alignment: .trailing).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(chrome.accent.color).help(editingText ? s.done : s.edit)
                    }
                    Group {
                        if editingText {
                            // 9 + the editor's own 5pt inset keeps the text where the rendered lines were.
                            BodyEditor(text: bind(\.body), font: ctx.nsFont(cardStyle.bodySize), color: NSColor(colors.ink.color),
                                       surface: colors.ink.isDark ? .light : .dark, showsScroller: false,
                                       growsWithText: true, minHeight: 140) { editingText = false }
                                .frame(minHeight: 140)
                                .padding(.horizontal, 9).padding(.vertical, 14)
                        } else {
                            Group {
                                if note.body.isEmpty {
                                    Text(s.bodyHint).font(ctx.font(cardStyle.bodySize)).opacity(0.5)
                                } else {
                                    NoteLinesView(note: note, ctx: ctx, ink: colors.ink.color) { store.toggleCheck(noteID, line: $0) }
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(14)
                            .contentShape(Rectangle())
                            // Same gesture as on a sticky: clicking the body opens the editor with the cursor in it.
                            .onTapGesture { LinkClick.unlessLinkOpened { editingText = true } }
                        }
                    }
                    .foregroundStyle(colors.ink.color)
                    .background(NoteBackground(style: cardStyle, colors: NoteColors(bg: HexColor(String(colors.bg.hex.prefix(7))), ink: colors.ink)))
                    .padding(NoteBackground.insets(cardStyle))
                }

                group {
                    row(s.alarm) {
                        Toggle(s.alarm, isOn: Binding(get: { note.alarm.isOn }, set: { store.setAlarm(noteID, on: $0) })).toggleStyle(.switch)
                    }
                    // Still editable while the alarm is off (picking a time switches it on), but it reads as inactive.
                    Group {
                        Divider()
                        row(oneOff ? s.date : s.time) {
                            DatePicker(oneOff ? s.date : s.time, selection: Binding(
                                get: { note.alarm.isOn ? note.alarm.date : note.alarm.freshDate },
                                set: { v in store.update(noteID) { $0.alarm.date = v; $0.alarm.isOn = true } }),
                                displayedComponents: oneOff ? [.date, .hourAndMinute] : [.hourAndMinute])
                        }
                        Divider()
                        row(s.repeatLabel) {
                            Picker(s.repeatLabel, selection: Binding(get: { note.alarm.repeatRule }, set: { store.setAlarmRepeat(noteID, $0) })) {
                                ForEach(RepeatRule.allCases) { Text(s.repeatNames[$0] ?? $0.rawValue).tag($0) }
                            }
                            .fixedSize()
                        }
                    }
                    .opacity(note.alarm.isOn ? 1 : 0.5)
                    if alarms.denied && note.alarm.isOn {
                        Divider()
                        VStack(alignment: .leading, spacing: 4) {
                            Label(s.notifyPermission, systemImage: "bell.slash").foregroundStyle(chrome.secondary.color)
                            Link(destination: AlarmScheduler.notificationSettingsURL) { Text(s.openSystemSettings).foregroundStyle(chrome.accent.color) }
                        }
                        .font(.system(size: 11))
                    }
                }
                // An armed alarm that macOS will never deliver should say so where it is set.
                .task(id: note.alarm.isOn) { await alarms.refreshDenied() }

                group {
                    HStack {
                        Text(s.color)
                        Spacer()
                        ColorSwatches(selected: note.color, ctx: ctx) { c in store.update(noteID) { $0.color = c } }
                    }
                    Divider()
                    row(s.keepOnTop) { Toggle(s.keepOnTop, isOn: bind(\.keepOnTop)).toggleStyle(.switch) }
                }

                HStack {
                    Button { NoteWindowManager.shared.open(noteID) } label: {
                        Label(s.openAsSticky, systemImage: "macwindow.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.large)
                    Button(role: .destructive, action: delete) { Image(systemName: "trash") }
                        .controlSize(.large).help(s.delete).accessibilityLabel(s.delete)
                }
            }
            // Controls stop stretching on very wide windows.
            .frame(maxWidth: 620, alignment: .leading)
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) { content() }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 10).fill(ctx.palette.chrome.card.color))
            .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(ctx.palette.chrome.separator.color))
    }

    /// Label on the left, control on the right: every row of a group lines up like the color row.
    private func row<Control: View>(_ label: String, @ViewBuilder _ control: () -> Control) -> some View {
        HStack {
            Text(label)
            Spacer()
            control().labelsHidden()
        }
    }

    private func bind<T>(_ kp: WritableKeyPath<Note, T>) -> Binding<T> {
        Binding(get: { store.note(noteID)?[keyPath: kp] ?? Note()[keyPath: kp] },
                set: { v in store.update(noteID) { $0[keyPath: kp] = v } })
    }
}

/// One chip per note color; the ring marks `selected` (none when several notes differ).
private struct ColorSwatches: View {
    let selected: NoteColor?
    let ctx: ThemeContext
    let pick: (NoteColor) -> Void

    var body: some View {
        let chrome = ctx.palette.chrome
        HStack(spacing: 4) {
            ForEach(NoteColor.allCases) { c in
                let col = ctx.palette.note(c)
                let name = ctx.s.colorNames[c] ?? c.rawValue
                Button { pick(c) } label: {
                    // The ring sits outside the chip with a gap, so it shows even on a chip in the accent color.
                    Circle().fill((col.swatch ?? col.bg).opaque).frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(chrome.separator.color))
                        .padding(4)
                        .overlay(Circle().strokeBorder(chrome.accent.color, lineWidth: 2).opacity(selected == c ? 1 : 0))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain).help(name)
                .accessibilityLabel(name).accessibilityAddTraits(selected == c ? .isSelected : [])
            }
        }
    }
}

/// Right column while several notes are selected: what can be done to all of them at once.
private struct MultiNoteInspector: View {
    let ids: [UUID]
    let ctx: ThemeContext
    let delete: () -> Void
    @EnvironmentObject var store: NoteStore

    var body: some View {
        let s = ctx.s
        let chrome = ctx.palette.chrome
        let wanted = Set(ids)
        let notes = store.notes.filter { wanted.contains($0.id) }
        let open = notes.filter(\.isOpen).map(\.id)
        // A stage or color they all share shows as chosen; a mix shows none.
        let stages = Set(notes.map(\.stageID))
        let colors = Set(notes.map(\.color))
        let stagePicker = Picker(s.stage, selection: Binding<String?>(
            get: { stages.count == 1 ? stages.first : nil },
            set: { v in if let v { for id in ids { store.update(id) { $0.stageID = v } } } })) {
            ForEach(store.stages) { Text(ctx.stageName($0)).tag(Optional($0.id)) }
        }
        return ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text(s.selected(notes.count)).font(ctx.font(22, .bold)).lineLimit(1).accessibilityAddTraits(.isHeader)

                // Segments while they fit, as in the single-note inspector.
                ViewThatFits(in: .horizontal) {
                    stagePicker.pickerStyle(.segmented).labelsHidden()
                    stagePicker.pickerStyle(.menu)
                }

                HStack {
                    Text(s.color)
                    Spacer()
                    ColorSwatches(selected: colors.count == 1 ? colors.first : nil, ctx: ctx) { c in
                        for id in ids { store.update(id) { $0.color = c } }
                    }
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 10).fill(chrome.card.color))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chrome.separator.color))

                // Stacked, so no label is cut short in a narrow window or a longer language.
                VStack(spacing: 10) {
                    Button { for id in ids { NoteWindowManager.shared.open(id) } } label: {
                        Label(s.openAsStickies, systemImage: "macwindow.badge.plus").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    Button { for id in open { NoteWindowManager.shared.close(id) } } label: {
                        Label(s.closeStickies, systemImage: "macwindow").frame(maxWidth: .infinity)
                    }
                    .disabled(open.isEmpty)
                    Button(role: .destructive, action: delete) {
                        Label(s.deleteNotes(notes.count), systemImage: "trash").frame(maxWidth: .infinity)
                    }
                }
                .controlSize(.large)
            }
            // Controls stop stretching on very wide windows.
            .frame(maxWidth: 620, alignment: .leading)
            .padding(22)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}
