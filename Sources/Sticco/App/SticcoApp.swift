import SwiftUI
import AppKit

@main
struct SticcoApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @ObservedObject private var settings = AppSettings.shared
    @ObservedObject private var updates = UpdateChecker.shared

    var body: some Scene {
        MenuBarExtra("Sticco", systemImage: "note.text") {
            let s = settings.strings
            Button(s.newNote) { NoteWindowManager.shared.newNote() }
            Button(s.dashboard) { AppActions.openDashboard() }
            Divider()
            Button(s.showAllNotes) { NoteWindowManager.shared.showAll() }
            Button(s.hideAllNotes) { NoteWindowManager.shared.hideAll() }
            Divider()
            Button(s.settings) { AppActions.openDashboard(settings: .general) }
            if let release = updates.latest {
                Button(s.updateAvailable(release.version)) { NSWorkspace.shared.open(release.url) }
            }
            Button(s.quit) { NSApp.terminate(nil) }
        }
        .commands { SticcoCommands(settings: settings) }
    }
}

struct SticcoCommands: Commands {
    @ObservedObject var settings: AppSettings

    var body: some Commands {
        let s = settings.strings
        CommandGroup(replacing: .appSettings) {
            Button("\(s.settings)…") { AppActions.openDashboard(settings: .general) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button(s.newNote) { NoteWindowManager.shared.newNote() }.keyboardShortcut("n")
            Button(s.dashboard) { AppActions.openDashboard() }.keyboardShortcut("0")
            // A menu command rather than a shortcut on a view: it shows in the menu bar and works from any Sticco window.
            Button(s.search) { AppActions.searchNotes() }.keyboardShortcut("f")
        }
        CommandGroup(after: .windowArrangement) {
            Button(s.showAllNotes) { NoteWindowManager.shared.showAll() }
            Button(s.hideAllNotes) { NoteWindowManager.shared.hideAll() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let reopenNotification = Notification.Name("io.github.tail-s.sticco.reopen")

    /// Two copies (e.g. one still in the DMG) would overwrite each other's notes file. Hand over to the running one.
    func applicationWillFinishLaunching(_ notification: Notification) {
        guard let bundleID = Bundle.main.bundleIdentifier else { return }
        let me = ProcessInfo.processInfo.processIdentifier
        if let other = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first(where: { $0.processIdentifier != me }) {
            DistributedNotificationCenter.default().postNotificationName(Self.reopenNotification, object: nil, userInfo: nil, deliverImmediately: true)
            other.activate(options: [])
            exit(0)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        MainActor.assumeIsolated {
            FontKit.registerUserFonts()
            if Snapshot.runIfRequested() { return }
            DistributedNotificationCenter.default().addObserver(forName: Self.reopenNotification, object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    if !NoteWindowManager.shared.bringOpenNotesToFront() { AppActions.openDashboard() }
                }
            }
            AppSettings.shared.applyAppearance()
            NoteWindowManager.shared.start()
            AlarmScheduler.shared.start()
            GlobalHotKey.registerNewNote()
            UpdateChecker.shared.start()
            if !NoteStore.shared.notes.contains(where: \.isOpen) { AppActions.openDashboard() }
            if let problem = NoteStore.shared.loadProblem { AppActions.explain(problem) }
        }
    }

    /// Dock click: bring the stickies on the desktop forward; the dashboard only opens when there are none.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        MainActor.assumeIsolated {
            if !NoteWindowManager.shared.bringOpenNotesToFront() { AppActions.openDashboard() }
        }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        MainActor.assumeIsolated { NoteStore.shared.saveNow() }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
}

@MainActor
enum AppActions {
    private static var dashboard: NSWindow?

    static func explain(_ problem: NoteStore.LoadProblem) {
        let s = AppSettings.shared.strings
        let alert = NSAlert()
        alert.alertStyle = .warning
        switch problem {
        case .unreadable(let copy):
            alert.messageText = s.loadErrorTitle
            alert.informativeText = s.loadErrorBody
            alert.addButton(withTitle: s.showInFinder)
            alert.addButton(withTitle: s.done)
            NSApp.activate(ignoringOtherApps: true)
            if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.activateFileViewerSelecting([copy]) }
        case .newerVersion:
            alert.messageText = s.newerFileTitle
            alert.informativeText = s.newerFileBody
            alert.addButton(withTitle: s.done)
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    /// Destructive confirmation. Esc is set by hand: AppKit only maps it to a button titled "Cancel" in the system language.
    static func confirm(_ title: String, _ body: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = body
        alert.addButton(withTitle: action).hasDestructiveAction = true
        alert.addButton(withTitle: AppSettings.shared.strings.cancel).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Deleting can't be undone yet, so a note with content asks first. Empty notes go without a question.
    static func confirmDelete(_ id: UUID) {
        let store = NoteStore.shared
        guard let note = store.note(id) else { return }
        let s = AppSettings.shared.strings
        let blank = (note.title + note.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let title = note.title.isEmpty ? s.untitled : note.title
        let shown = title.count > 40 ? String(title.prefix(40)) + "…" : title
        guard blank || confirm(s.deleteConfirm(shown), s.deleteConfirmBody, action: s.delete) else { return }
        store.delete(id)
    }

    /// Opens the dashboard's note list with the cursor in the search field.
    static func searchNotes() {
        DashboardRouter.shared.settingsPane = nil
        DashboardRouter.shared.searchRequested = true
        openDashboard()
    }

    static func openDashboard(settings pane: SettingsPane? = nil) {
        if let pane { DashboardRouter.shared.settingsPane = pane }
        if dashboard == nil {
            let w = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1080, height: 680),
                             styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
                             backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.title = "Sticco"
            w.titlebarAppearsTransparent = true
            w.titleVisibility = .hidden
            w.minSize = NSSize(width: 900, height: 560)
            w.contentView = NSHostingView(rootView: DashboardView()
                .environmentObject(NoteStore.shared)
                .environmentObject(AppSettings.shared)
                .environmentObject(ThemeStore.shared))
            w.center()
            w.setFrameAutosaveName("SticcoDashboard")
            dashboard = w
        }
        dashboard?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }
}
