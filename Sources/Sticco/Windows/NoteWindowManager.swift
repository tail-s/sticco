import AppKit
import SwiftUI
import Combine

final class NoteWindow: NSWindow {
    var noteID = UUID()
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { true }
}

/// Each note lives in its own borderless-looking window. This keeps them in sync with the store.
@MainActor
final class NoteWindowManager: NSObject, NSWindowDelegate {
    static let shared = NoteWindowManager()
    private var windows: [UUID: NoteWindow] = [:]
    private var bag = Set<AnyCancellable>()
    private let store = NoteStore.shared
    private let settings = AppSettings.shared

    func start() {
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
        let minHeight = (150 * max(1, settings.textScale)).rounded()
        return NSSize(width: max(frameSize.width, 220), height: max(frameSize.height, minHeight))
    }

    func windowWillClose(_ notification: Notification) {
        guard let w = notification.object as? NoteWindow else { return }
        let id = w.noteID
        if windows[id] != nil {
            windows[id] = nil
            store.update(id) { $0.isOpen = false }
            store.deleteIfEmpty(id)
        }
    }

    func windowDidMove(_ notification: Notification) { saveFrame(notification) }
    func windowDidEndLiveResize(_ notification: Notification) { saveFrame(notification) }

    private func saveFrame(_ notification: Notification) {
        guard let w = notification.object as? NoteWindow else { return }
        let rect = CodableRect(w.frame)
        store.update(w.noteID) { $0.frame = rect }
    }
}
