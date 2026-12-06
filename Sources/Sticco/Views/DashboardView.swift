import SwiftUI

/// Lets menus open the dashboard on a settings pane.
@MainActor
final class DashboardRouter: ObservableObject {
    static let shared = DashboardRouter()
    @Published var settingsPane: SettingsPane?
    /// Set by the Search Notes menu command; the dashboard focuses its search field and clears it.
    @Published var searchRequested = false
    /// The note a delete just moved to Recently Deleted; the dashboard offers to undo it for a few seconds.
    @Published var lastDeleted: UUID?
    /// Whether that note's sticky was on the desktop, so Undo can put it back.
    var lastDeletedWasOpen = false
}

enum DashboardFilter: Hashable {
    case all, desktop, alarm, trash, stage(String), color(NoteColor)
}

/// Three columns, as in design B: sidebar filters · note list · inspector. Board mode swaps list + inspector for stage columns.
struct DashboardView: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.colorScheme) private var scheme
    @State private var filter: DashboardFilter = .all
    @State private var query = ""
    @State private var selected: UUID?
    /// The board column a dragged card is hovering over.
    @State private var dropStage: String?
    @FocusState private var listFocused: Bool
    @FocusState private var searchFocused: Bool
    @AppStorage("dashboardBoard") private var storedBoardMode = false
    @ObservedObject private var router = DashboardRouter.shared
    /// Snapshots force a view mode without touching the saved preference.
    private let boardOverride: Bool?

    init(boardOverride: Bool? = nil) { self.boardOverride = boardOverride }

    private var boardMode: Bool { boardOverride ?? storedBoardMode }
    private var searching: Bool { !query.trimmingCharacters(in: .whitespaces).isEmpty }

    var body: some View {
        let ctx = ThemeContext(settings: settings, themes: themes, scheme: scheme)
        let chrome = ctx.palette.chrome
        let notes = filtered()
        // A selected note that still exists stays in the inspector even when an edit takes it out of the search
        // or filter; anything else falls back to the first row, so the inspector is never empty beside a list.
        let current = selected.flatMap { store.note($0)?.id } ?? notes.first?.id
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
                            list(notes, ctx, current).frame(width: 340)
                            Divider()
                            NoteInspector(noteID: current, ctx: ctx) { delete(current, notes, current) }.id(current)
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
                guard let id = router.lastDeleted else { return }
                try? await Task.sleep(for: .seconds(6))
                if !Task.isCancelled, router.lastDeleted == id { router.lastDeleted = nil }
            }
        }
        .foregroundStyle(chrome.text.color)
        .tint(chrome.accent.color)
        .environment(\.chrome, chrome)
        .environment(\.locale, ctx.language.locale)
        .frame(minWidth: 900, minHeight: 560)
        // A delete made before the dashboard was on screen is old news by now.
        .onAppear { router.lastDeleted = nil; repairSelection(); takeSearchRequest() }
        .onChange(of: router.searchRequested) { _, _ in takeSearchRequest() }
        .onChange(of: filter) { _, _ in repairSelection() }
        .onChange(of: query) { _, _ in repairSelection() }
        // The selected note can disappear by any route: a context menu, the sticky's own menu, closing an empty sticky.
        .onChange(of: store.notes.map(\.id)) { _, ids in
            if let s = selected, !ids.contains(s) { repairSelection() }
        }
        // With nothing selected the inspector shows the first row; pin that choice so a later edit elsewhere can't swap the note being edited.
        .onChange(of: notes.first?.id) { _, first in if selected == nil { selected = first } }
    }

    // MARK: Selection

    /// Keeps the selection on a listed note. Runs when the filter, the search or the set of notes changes,
    /// never while the inspector edits a note out of the list.
    private func repairSelection() {
        let notes = filtered()
        if let s = selected, notes.contains(where: { $0.id == s }) { return }
        selected = notes.first?.id
    }

    /// ⌘F arrives from the menu bar; the field takes focus once the toolbar is on screen.
    private func takeSearchRequest() {
        guard router.searchRequested else { return }
        router.searchRequested = false
        DispatchQueue.main.async { searchFocused = true }
    }

    /// Deleting the selected note moves the selection to its neighbour instead of jumping to the top of the list.
    private func delete(_ id: UUID, _ notes: [Note], _ current: UUID) {
        let i = notes.firstIndex { $0.id == id }
        let neighbour = i.flatMap { $0 + 1 < notes.count ? notes[$0 + 1].id : ($0 > 0 ? notes[$0 - 1].id : nil) }
        AppActions.deleteNote(id)
        if id == current, store.note(id) == nil { selected = neighbour ?? notes.first { $0.id != id }?.id }
    }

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
        return store.notes
            .filter { Self.matches($0, filter) }
            .filter { q.isEmpty || $0.title.lowercased().contains(q) || $0.body.lowercased().contains(q) }
            .sorted { $0.updatedAt > $1.updatedAt }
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

    private func list(_ notes: [Note], _ ctx: ThemeContext, _ current: UUID) -> some View {
        // The inspector can hold a note the list no longer shows; Return and Delete then have no row to act on.
        let listed = notes.contains { $0.id == current }
        return Group {
            if notes.isEmpty {
                Text(searching ? ctx.s.noResults : ctx.s.noNotes).foregroundStyle(ctx.palette.chrome.secondary.color)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollViewReader { proxy in
                    ScrollView {
                        LazyVStack(spacing: 2) {
                            ForEach(notes) { note in
                                NoteRow(note: note, ctx: ctx, isSelected: note.id == current,
                                        select: { selected = note.id; listFocused = true },
                                        delete: { delete(note.id, notes, current) })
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
                    .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                        let i = notes.firstIndex { $0.id == current } ?? -1
                        let j = min(max(i + (press.key == .downArrow ? 1 : -1), 0), notes.count - 1)
                        selected = notes[j].id
                        proxy.scrollTo(notes[j].id)
                        return .handled
                    }
                    .onKeyPress(.return) {
                        guard listed else { return .ignored }
                        NoteWindowManager.shared.open(current)
                        return .handled
                    }
                    .onDeleteCommand { if listed { delete(current, notes, current) } }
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
        if let id = router.lastDeleted, router.settingsPane == nil, store.trash.contains(where: { $0.id == id }) {
            HStack(spacing: 14) {
                Label(ctx.s.movedToTrash, systemImage: "trash")
                Button(ctx.s.undo) {
                    store.restore(id, reopen: router.lastDeletedWasOpen)
                    selected = id
                    router.lastDeleted = nil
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
                        // Newest first by creation: ticking a box or cycling a stage must not move the card under the pointer.
                        let column = notes.filter { $0.stageID == stage.id }.sorted { ($0.createdAt, $0.id.uuidString) > ($1.createdAt, $1.id.uuidString) }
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
    /// The list deletes through the dashboard so its selection can follow; cards just ask and delete.
    let delete: () -> Void
    @EnvironmentObject var store: NoteStore

    func body(content: Content) -> some View {
        content
            .simultaneousGesture(TapGesture(count: 2).onEnded { NoteWindowManager.shared.open(note.id) })
            .contextMenu {
                Button(ctx.s.openAsSticky) { NoteWindowManager.shared.open(note.id) }
                if note.isOpen { Button(ctx.s.closeSticky) { NoteWindowManager.shared.close(note.id) } }
                Menu(ctx.s.stage) {
                    ForEach(store.stages) { st in Button(ctx.stageName(st)) { store.update(note.id) { $0.stageID = st.id } } }
                }
                Menu(ctx.s.color) {
                    ForEach(NoteColor.allCases) { c in Button(ctx.s.colorNames[c] ?? c.rawValue) { store.update(note.id) { $0.color = c } } }
                }
                Divider()
                Button(ctx.s.delete, role: .destructive, action: delete)
            }
    }
}

private struct NoteRow: View {
    let note: Note
    let ctx: ThemeContext
    let isSelected: Bool
    let select: () -> Void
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
                    Button { select(); store.cycleStage(note.id) } label: {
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
        .modifier(NoteActions(note: note, ctx: ctx, delete: delete))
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
    @FocusState private var bodyFocused: Bool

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
                        Button { if editingText { editingText = false } else { beginEdit() } } label: {
                            Label(editingText ? s.done : s.edit, systemImage: editingText ? "checkmark.circle.fill" : "pencil")
                                .labelStyle(.iconOnly).font(.system(size: 13, weight: .semibold))
                                .frame(width: 24, height: 20, alignment: .trailing).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).foregroundStyle(chrome.accent.color).help(editingText ? s.done : s.edit)
                    }
                    Group {
                        if editingText {
                            // 9 + the editor's own 5pt inset keeps the text where the rendered lines were.
                            TextEditor(text: bind(\.body)).font(ctx.font(cardStyle.bodySize)).scrollContentBackground(.hidden)
                                .scrollIndicators(.never)
                                .frame(minHeight: 140)
                                .focused($bodyFocused)
                                .onExitCommand { editingText = false }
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
                            .onTapGesture { beginEdit() }
                        }
                    }
                    .foregroundStyle(colors.ink.color)
                    .background(NoteBackground(style: cardStyle, colors: NoteColors(bg: HexColor(String(colors.bg.hex.prefix(7))), ink: colors.ink)))
                    .padding(NoteBackground.insets(cardStyle))
                    .onChange(of: bodyFocused) { _, focused in if !focused { editingText = false } }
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
                        HStack(spacing: 4) {
                            ForEach(NoteColor.allCases) { c in
                                let col = ctx.palette.note(c)
                                let name = s.colorNames[c] ?? c.rawValue
                                Button { store.update(noteID) { $0.color = c } } label: {
                                    // The ring sits outside the chip with a gap, so it shows even on a chip in the accent color.
                                    Circle().fill((col.swatch ?? col.bg).opaque).frame(width: 16, height: 16)
                                        .overlay(Circle().strokeBorder(chrome.separator.color))
                                        .padding(4)
                                        .overlay(Circle().strokeBorder(chrome.accent.color, lineWidth: 2).opacity(note.color == c ? 1 : 0))
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain).help(name)
                                .accessibilityLabel(name).accessibilityAddTraits(note.color == c ? .isSelected : [])
                            }
                        }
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

    /// Same gesture as on a sticky: clicking the body opens the editor with the cursor in it.
    private func beginEdit() {
        editingText = true
        DispatchQueue.main.async { bodyFocused = true }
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
