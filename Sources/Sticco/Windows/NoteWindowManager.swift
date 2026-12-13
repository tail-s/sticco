import AppKit
import SwiftUI
import Combine

final class NoteWindow: NSWindow {
    var noteID = UUID()
    /// Showing only the title bar and subtitle. Meanwhile `Note.frame` keeps the expanded frame.
    var isCollapsed = false
    /// The collapsed note's height as NoteView last measured it, without the title bar area above the note.
    var collapsedContentHeight: CGFloat?
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }

    /// The click that brings Sticco forward from another app only brings this sticky forward: it doesn't tick a box,
    /// press a button or start editing. It is stopped here rather than in the hosting view: SwiftUI accepts that first
    /// click for buttons and text fields, and in the body or the subtitle it lands on views of its own that answer for themselves.
    override func sendEvent(_ event: NSEvent) {
        guard event.type == .leftMouseDown,
              FirstClick.bringsAppForward(appActive: NSApp.isActive, activatedAt: FirstClick.lastActivation, click: event.timestamp)
        else { return super.sendEvent(event) }
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        makeKeyAndOrderFront(nil)
        // The same press can still drag the sticky; a plain click ends here.
        performDrag(with: event)
    }
}

/// Tells the click that brings Sticco forward from another app apart from a click inside Sticco.
@MainActor
enum FirstClick {
    /// When Sticco last became the active app, on the clock `NSEvent.timestamp` uses.
    private(set) static var lastActivation: TimeInterval = -.infinity
    private static var observer: NSObjectProtocol?

    static func start() {
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(forName: NSApplication.willBecomeActiveNotification, object: nil, queue: nil) { _ in
            MainActor.assumeIsolated { lastActivation = ProcessInfo.processInfo.systemUptime }
        }
    }

    /// The click arrived while another app was active, or Sticco became active only after the click happened, so
    /// because of it. Which of the two a window sees depends on when AppKit activates the app, so both count.
    nonisolated static func bringsAppForward(appActive: Bool, activatedAt: TimeInterval, click: TimeInterval) -> Bool {
        !appActive || activatedAt >= click
    }
}

/// Frame arithmetic for collapsing. Collapsed or expanded, a sticky keeps its top edge and width.
enum StickyFrames {
    /// The sticky's height while expanded, when it has never been saved.
    static let defaultHeight: CGFloat = 300

    /// `frame` cut to `height`, below the same top edge.
    static func collapsed(_ frame: CGRect, height: CGFloat) -> CGRect {
        CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
    }

    /// `frame` grown to `height` below the same top edge, moved up only as far as it takes to keep its bottom on `visible`.
    /// Without `visible`, it is the expanded frame a collapsed sticky saves.
    static func expanded(_ frame: CGRect, height: CGFloat, visible: CGRect? = nil) -> CGRect {
        var result = CGRect(x: frame.minX, y: frame.maxY - height, width: frame.width, height: height)
        if let visible, result.minY < visible.minY { result.origin.y = min(visible.minY, visible.maxY - height) }
        return result
    }

    /// Until NoteView has measured it: the 26pt title bar, the subtitle line with its padding, and the theme's shadow inset.
    static func estimatedCollapsedHeight(titleSize: Double, bottomInset: CGFloat) -> CGFloat {
        26 + 4 + (titleSize * 1.3).rounded(.up) + 8 + bottomInset
    }
}

/// Each note lives in its own borderless-looking window. This keeps them in sync with the store.
@MainActor
final class NoteWindowManager: NSObject, NSWindowDelegate, ObservableObject {
    static let shared = NoteWindowManager()
    /// The note whose sticky is the key window, for the Note menu. nil while another window (or no window) is key.
    @Published private(set) var keyNoteID: UUID?
    private var windows: [UUID: NoteWindow] = [:]
    private var bag = Set<AnyCancellable>()
    private let store = NoteStore.shared
    private let settings = AppSettings.shared

    func start() {
        FirstClick.start()
        for note in store.notes where note.isOpen { open(note.id, activate: false) }
        settings.$themeID.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshStyles() } }
            .store(in: &bag)
        settings.$showOnAllSpaces.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in DispatchQueue.main.async { self?.refreshStyles() } }
            .store(in: &bag)
        store.$notes.receive(on: RunLoop.main)
            .sink { [weak self] notes in self?.reconcile(notes) }
            .store(in: &bag)
    }

    private var focusRequests = Set<UUID>()
    private let hiddenKey = "notesHiddenByHideAll"

    /// NoteView asks once on appear whether it should put the cursor in its title.
    func takeFocusRequest(_ id: UUID) -> Bool { focusRequests.remove(id) != nil }

    func open(_ id: UUID, activate: Bool = true, focus: Bool = false) {
        if focus { focusRequests.insert(id) }
        if let w = windows[id] {
            w.makeKeyAndOrderFront(nil)
            if activate { NSApp.activate(ignoringOtherApps: true) }
            return
        }
        guard let note = store.note(id) else { return }
        let frame = onScreen(note.frame?.rect) ?? cascadeFrame()
        let w = NoteWindow(contentRect: frame, styleMask: [.titled, .closable, .resizable, .fullSizeContentView],
                           backing: .buffered, defer: false)
        w.noteID = id
        w.title = windowTitle(note)
        w.titlebarAppearsTransparent = true
        w.titleVisibility = .hidden
        for b in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] { w.standardWindowButton(b)?.isHidden = true }
        w.isOpaque = false
        w.backgroundColor = .clear
        w.isMovableByWindowBackground = true
        w.isReleasedWhenClosed = false
        w.tabbingMode = .disallowed
        w.minSize = NSSize(width: 220, height: 150)
        w.delegate = self
        let host = NSHostingView(rootView: NoteView(noteID: id)
            .environmentObject(store).environmentObject(settings).environmentObject(ThemeStore.shared))
        host.sizingOptions = []
        w.contentView = host
        w.setFrame(frame, display: false)
        windows[id] = w
        apply(note, to: w)
        if !note.isOpen { store.update(id) { $0.isOpen = true } }
        w.makeKeyAndOrderFront(nil)
        if activate { NSApp.activate(ignoringOtherApps: true) }
    }

    /// Hides the sticky from the desktop; the note stays in the dashboard.
    func close(_ id: UUID) {
        store.update(id) { $0.isOpen = false }
        windows[id]?.close()
        store.deleteIfEmpty(id)
    }

    /// Collapses or expands a note, and its sticky right away.
    func setCollapsed(_ id: UUID, _ collapsed: Bool) {
        store.update(id) { $0.isCollapsed = collapsed }
        if let w = windows[id], let note = store.note(id) { applyCollapse(note, to: w) }
    }

    /// NoteView measured its collapsed height: the window takes it, keeping its top edge.
    func collapsedContentHeight(_ id: UUID, _ height: CGFloat) {
        guard let w = windows[id], height > 0 else { return }
        w.collapsedContentHeight = height
        // During a live resize only the width changes; the height follows when it ends.
        if w.isCollapsed, !w.inLiveResize { fitCollapsed(w) }
    }

    func newNote(stageID: String? = nil) {
        let note = store.createNote(stageID: stageID)
        open(note.id, focus: true)
    }

    /// Brings back the stickies "Hide All" put away (not every note ever closed), then raises them all.
    func showAll() {
        let hidden = (UserDefaults.standard.stringArray(forKey: hiddenKey) ?? []).compactMap(UUID.init(uuidString:))
        UserDefaults.standard.removeObject(forKey: hiddenKey)
        for id in hidden where store.note(id) != nil { open(id, activate: false) }
        bringOpenNotesToFront()
    }
    /// Raises every sticky that is on the desktop above other apps' windows. Returns false when there is none.
    @discardableResult
    func bringOpenNotesToFront() -> Bool {
        guard !windows.isEmpty else { return false }
        NSApp.activate(ignoringOtherApps: true)
        for w in windows.values { w.orderFrontRegardless() }
        return true
    }

    func hideAll() {
        let ids = Array(windows.keys)
        UserDefaults.standard.set(ids.map(\.uuidString), forKey: hiddenKey)
        for id in ids { close(id) }
    }

    func refreshStyles() {
        for (id, w) in windows { if let n = store.note(id) { apply(n, to: w) }; w.invalidateShadow() }
    }

    private func apply(_ note: Note, to w: NoteWindow) {
        w.level = note.keepOnTop ? .floating : .normal
        // On all desktops, a sticky stays on screen when the user switches to another one.
        w.collectionBehavior = settings.showOnAllSpaces ? [.canJoinAllSpaces, .fullScreenAuxiliary] : [.fullScreenAuxiliary]
        let style = ThemeStore.shared.theme(settings.themeID).note
        w.hasShadow = style.shadow == .soft
        w.alphaValue = note.opacity
        applyCollapse(note, to: w)
    }

    private func applyCollapse(_ note: Note, to w: NoteWindow) {
        guard w.isCollapsed != note.isCollapsed else { return }
        // A collapsed sticky is shorter than any expanded one may be; `windowWillResize` keeps its height.
        w.minSize.height = note.isCollapsed ? 0 : 150
        if note.isCollapsed {
            // The window is still expanded: that is the frame to come back to.
            let expanded = CodableRect(w.frame)
            if note.frame != expanded { store.update(note.id) { $0.frame = expanded } }
            w.isCollapsed = true
            fitCollapsed(w)
        } else {
            w.isCollapsed = false
            let height = note.frame.map { CGFloat($0.height) } ?? StickyFrames.defaultHeight
            w.setFrame(StickyFrames.expanded(w.frame, height: height, visible: (w.screen ?? NSScreen.main)?.visibleFrame), display: true)
        }
    }

    /// Fits a collapsed window to its content: NoteView's measurement, or an estimate until there is one.
    private func fitCollapsed(_ w: NoteWindow) {
        let style = ThemeStore.shared.theme(settings.themeID).note
        let content = w.collapsedContentHeight
            ?? StickyFrames.estimatedCollapsedHeight(titleSize: style.titleSize * settings.textScale, bottomInset: NoteBackground.insets(style).bottom)
        // The hosting view keeps the window's title bar area clear above the note, so the window is that much taller.
        let height = content + (w.contentView?.safeAreaInsets.top ?? 0)
        let frame = StickyFrames.collapsed(w.frame, height: height)
        if frame != w.frame { w.setFrame(frame, display: true) }
    }

    /// Never drawn on the sticky, but it names the window in the Window menu, Mission Control and VoiceOver.
    /// Names the sticky for the Window menu, the Dock and VoiceOver; capped so a pasted paragraph doesn't become a menu item.
    private func windowTitle(_ note: Note) -> String {
        let title = note.title.trimmingCharacters(in: .whitespaces)
        let raw = !title.isEmpty ? title
            : note.lines.first { !$0.text.trimmingCharacters(in: .whitespaces).isEmpty }?.text ?? settings.strings.untitled
        let t = raw.trimmingCharacters(in: .whitespaces)
        return t.count > 60 ? String(t.prefix(60)) + "…" : t
    }

    private func reconcile(_ notes: [Note]) {
        let byID = Dictionary(notes.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        for (id, w) in windows {
            guard let n = byID[id] else { windows[id] = nil; w.close(); continue }
            if !n.isOpen { windows[id] = nil; w.close(); continue }
            let level: NSWindow.Level = n.keepOnTop ? .floating : .normal
            if w.level != level { w.level = level }
            let title = windowTitle(n)
            if w.title != title { w.title = title }
            if w.alphaValue != CGFloat(n.opacity) { w.alphaValue = n.opacity }
            applyCollapse(n, to: w)
        }
        for n in notes where n.isOpen && windows[n.id] == nil { open(n.id, activate: false) }
    }

    /// A saved frame that no longer touches any screen (e.g. a monitor was unplugged) is replaced, keeping its size.
    private func onScreen(_ rect: CGRect?) -> CGRect? {
        guard let rect else { return nil }
        let grip = rect.insetBy(dx: min(60, rect.width / 3), dy: min(40, rect.height / 3))
        if NSScreen.screens.contains(where: { $0.visibleFrame.intersects(grip) }) { return rect }
        var moved = cascadeFrame()
        moved.size = rect.size
        return moved
    }

    private func cascadeFrame() -> CGRect {
        let screen = NSScreen.main?.visibleFrame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let offset = CGFloat(windows.count % 8) * 28
        return CGRect(x: screen.midX - 150 + offset, y: screen.midY - 60 - offset, width: 300, height: 300)
    }

    // MARK: NSWindowDelegate

    /// The smallest a sticky can be dragged to: taller with bigger text, so the footer and a line of the body still fit.
    /// Enforced here rather than with `minSize`, which the SwiftUI hosting view resets to zero whenever the note changes.
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        // Collapsed, only the width changes: the height is the title bar's and the subtitle's.
        if (sender as? NoteWindow)?.isCollapsed == true { return NSSize(width: max(frameSize.width, 220), height: sender.frame.height) }
        let minHeight = (150 * max(1, settings.textScale)).rounded()
        return NSSize(width: max(frameSize.width, 220), height: max(frameSize.height, minHeight))
    }

    func windowDidBecomeKey(_ notification: Notification) {
        if let w = notification.object as? NoteWindow { keyNoteID = w.noteID }
    }

    func windowDidResignKey(_ notification: Notification) {
        if let w = notification.object as? NoteWindow, keyNoteID == w.noteID { keyNoteID = nil }
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NoteWindow else { return }
        let id = w.noteID
        if keyNoteID == id { keyNoteID = nil }
        if windows[id] != nil {
            windows[id] = nil
            store.update(id) { $0.isOpen = false }
            store.deleteIfEmpty(id)
        }
    }

    func windowDidMove(_ notification: Notification) { saveFrame(notification) }
    func windowDidEndLiveResize(_ notification: Notification) {
        // A new width can change a collapsed note's height (a long subtitle drops the stage below it).
        if let w = notification.object as? NoteWindow, w.isCollapsed { fitCollapsed(w) }
        saveFrame(notification)
    }

    private func saveFrame(_ notification: Notification) {
        guard let w = notification.object as? NoteWindow else { return }
        let id = w.noteID
        // Collapsed, the window is shorter than the note: what is kept is the expanded height under the window's top edge.
        let frame = w.isCollapsed
            ? StickyFrames.expanded(w.frame, height: store.note(id)?.frame.map { CGFloat($0.height) } ?? StickyFrames.defaultHeight)
            : w.frame
        store.update(id) { $0.frame = CodableRect(frame) }
    }
}

/// The Note menu: commands for the sticky in front (the key window). They are all disabled while no sticky is key,
/// for example while the dashboard is in front.
struct NoteCommands: Commands {
    @ObservedObject var settings: AppSettings
    @ObservedObject private var windows = NoteWindowManager.shared
    @ObservedObject private var store = NoteStore.shared

    var body: some Commands {
        let s = settings.strings
        let note = windows.keyNoteID.flatMap { store.note($0) }
        CommandMenu(s.noteMenu) {
            Group {
                Toggle(s.keepOnTop, isOn: binding(note, \.keepOnTop, else: false))
                    .keyboardShortcut("f", modifiers: [.command, .option])
                Button(note?.isCollapsed == true ? s.expand : s.collapse) {
                    if let note { NoteWindowManager.shared.setCollapsed(note.id, !note.isCollapsed) }
                }
                .keyboardShortcut("c", modifiers: [.command, .option])
                Picker(s.opacity, selection: binding(note, \.opacity, else: 1)) {
                    ForEach(Note.opacities, id: \.self) { Text(NoteOpacity.label($0, locale: settings.language.locale)).tag($0) }
                }
                Menu(s.color) {
                    // Toggles rather than a picker, so that each color carries its shortcut.
                    ForEach(Array(NoteColor.allCases.enumerated()), id: \.element) { i, color in
                        Toggle(s.colorNames[color] ?? color.rawValue, isOn: Binding(
                            get: { note?.color == color },
                            set: { on in if on, let note { store.update(note.id) { $0.color = color } } }))
                        .keyboardShortcut(KeyEquivalent(Character(String(i + 1))), modifiers: .command)
                    }
                }
                Picker(s.stage, selection: binding(note, \.stageID, else: store.stages.first?.id ?? "")) {
                    ForEach(store.stages) { Text(s.stageName($0)).tag($0.id) }
                }
                Divider()
                // Not ⌘⌫: in the body editor that deletes to the start of the line, and the menu would win.
                Button(s.delete) { if let note { AppActions.deleteNote(note.id) } }
                    .keyboardShortcut(.delete, modifiers: [.command, .option])
            }
            .disabled(note == nil)
        }
    }

    private func binding<T>(_ note: Note?, _ keyPath: WritableKeyPath<Note, T>, else fallback: T) -> Binding<T> {
        Binding(get: { note?[keyPath: keyPath] ?? fallback },
                set: { value in if let id = note?.id { store.update(id) { $0[keyPath: keyPath] = value } } })
    }
}
