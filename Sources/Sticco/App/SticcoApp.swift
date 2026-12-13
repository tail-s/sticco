import SwiftUI
import AppKit
import Combine
import UniformTypeIdentifiers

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
                Button(s.updateAvailable(release.version)) { Updater.shared.showUpdate(orOpen: release.url) }
            }
            Button(s.quit) { NSApp.terminate(nil) }
        }
        .commands {
            SticcoCommands(settings: settings)
            NoteCommands(settings: settings)
        }
    }
}

struct SticcoCommands: Commands {
    @ObservedObject var settings: AppSettings
    /// The same stored value as the dashboard's sort menu.
    @AppStorage("dashboardSort") private var dashboardSort: DashboardSort = .edited

    var body: some Commands {
        let s = settings.strings
        CommandGroup(after: .appInfo) {
            Button("\(s.checkNow)…") { Updater.shared.showUpdate() }
        }
        CommandGroup(replacing: .appSettings) {
            Button("\(s.settings)…") { AppActions.openDashboard(settings: .general) }.keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button(s.newNote) { NoteWindowManager.shared.newNote() }.keyboardShortcut("n")
            Button(s.dashboard) { AppActions.openDashboard() }.keyboardShortcut("0")
            // A menu command rather than a shortcut on a view: it shows in the menu bar and works from any Sticco window.
            Button(s.search) { AppActions.searchNotes() }.keyboardShortcut("f")
        }
        CommandGroup(replacing: .importExport) {
            Button(s.importStickies) { AppActions.importStickies() }
            Button(s.exportMarkdown) { AppActions.exportMarkdown() }
        }
        CommandGroup(before: .toolbar) {
            Button(s.textBigger) { settings.textScale = AppSettings.textScale(steppedFrom: settings.textScale, by: 1) }
                .keyboardShortcut("+").disabled(settings.textScale >= AppSettings.textScales.last ?? 1)
            Button(s.textSmaller) { settings.textScale = AppSettings.textScale(steppedFrom: settings.textScale, by: -1) }
                .keyboardShortcut("-").disabled(settings.textScale <= AppSettings.textScales.first ?? 1)
            Button(s.textDefault) { settings.textScale = 1 }.disabled(settings.textScale == 1)
            Divider()
            // A picker in a menu is a submenu with a checkmark on the current choice.
            Picker(s.sortBy, selection: $dashboardSort) {
                ForEach(DashboardSort.allCases, id: \.self) { Text($0.label(s)).tag($0) }
            }
            Divider()
        }
        CommandGroup(after: .windowArrangement) {
            Button(s.showAllNotes) { NoteWindowManager.shared.showAll() }
            Button(s.hideAllNotes) { NoteWindowManager.shared.hideAll() }
        }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    static let reopenNotification = Notification.Name("io.github.tail-s.sticco.reopen")
    private var watches = Set<AnyCancellable>()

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
            GlobalHotKey.apply(AppSettings.shared.newNoteHotKey)
            Updater.shared.start()
            UpdateChecker.shared.start()
            // Launched from an alarm notification: its handler decides what to show (a button on it shows nothing).
            let fromNotification = notification.userInfo?[NSApplication.launchUserNotificationUserInfoKey] != nil
            if !fromNotification, !NoteStore.shared.notes.contains(where: \.isOpen) { AppActions.openDashboard() }
            if let problem = NoteStore.shared.loadProblem { AppActions.explain(problem) }
            // Said once per failure: the store keeps retrying on its own.
            NoteStore.shared.$saveFailed.removeDuplicates().filter { $0 }.receive(on: RunLoop.main)
                .sink { _ in MainActor.assumeIsolated { AppActions.explainSaveFailure() } }
                .store(in: &watches)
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

    /// For the update notice's link: Sparkle's update window instead of the release page, where Sparkle is available.
    static let openUpdate = OpenURLAction { url in
        guard Updater.shared.isAvailable else { return .systemAction }
        Updater.shared.showUpdate(orOpen: url)
        return .handled
    }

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
    /// Return does nothing on purpose: the first button would otherwise be the default, and it is the destructive one.
    static func confirm(_ title: String, _ body: String, action: String) -> Bool {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = body
        let destructive = alert.addButton(withTitle: action)
        destructive.hasDestructiveAction = true
        destructive.keyEquivalent = ""
        alert.addButton(withTitle: AppSettings.shared.strings.cancel).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func shortTitle(_ note: Note) -> String {
        let title = note.title.isEmpty ? AppSettings.shared.strings.untitled : note.title
        return title.count > 40 ? String(title.prefix(40)) + "…" : title
    }

    /// Deleting moves a note to Recently Deleted, so it doesn't ask. A note with nothing in it is simply dropped.
    static func deleteNote(_ id: UUID) { deleteNotes([id]) }

    /// Several notes from the dashboard's selection: no question either, and one Undo brings them all back.
    static func deleteNotes(_ ids: [UUID]) {
        let store = NoteStore.shared
        let notes = ids.compactMap { store.note($0) }
        guard !notes.isEmpty else { return }
        store.moveToTrash(notes.map(\.id))
        let blank = notes.filter { ($0.title + $0.body).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        for note in blank { store.deletePermanently(note.id) }
        let kept = notes.filter { note in !blank.contains { $0.id == note.id } }
        guard !kept.isEmpty else { return }
        DashboardRouter.shared.lastDeletedOpen = Set(kept.filter(\.isOpen).map(\.id))
        DashboardRouter.shared.lastDeleted = kept.map(\.id)
    }

    static func deleteForever(_ id: UUID) {
        let store = NoteStore.shared
        guard let note = store.trash.first(where: { $0.id == id }) else { return }
        let s = AppSettings.shared.strings
        guard confirm(s.deleteConfirm(shortTitle(note)), s.deleteConfirmBody, action: s.deleteForever) else { return }
        store.deletePermanently(id)
    }

    static func emptyTrash() {
        let store = NoteStore.shared
        guard !store.trash.isEmpty else { return }
        let s = AppSettings.shared.strings
        let title = store.trash.count == 1 ? s.deleteConfirm(shortTitle(store.trash[0])) : s.emptyTrashConfirm(store.trash.count)
        guard confirm(title, s.deleteConfirmBody, action: s.emptyTrash) else { return }
        store.emptyTrash()
    }

    private static func warn(_ title: String, _ body: String = "") {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = title
        alert.informativeText = body
        alert.addButton(withTitle: AppSettings.shared.strings.done)
        NSApp.activate(ignoringOtherApps: true)
        alert.runModal()
    }

    static func explainSaveFailure() {
        let s = AppSettings.shared.strings
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = s.saveFailedTitle
        alert.informativeText = s.saveFailedBody
        alert.addButton(withTitle: s.showInFinder)
        alert.addButton(withTitle: s.done)
        NSApp.activate(ignoringOtherApps: true)
        if alert.runModal() == .alertFirstButtonReturn { NSWorkspace.shared.open(NoteStore.supportDirectory) }
    }

    /// Pick a backup (or any Sticco notes file) and replace the current notes with it, after a copy of them is set aside.
    static func restoreFromBackup() {
        let s = AppSettings.shared.strings
        let store = NoteStore.shared
        try? FileManager.default.createDirectory(at: store.backupsDirectory, withIntermediateDirectories: true)
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.json]
        panel.allowsMultipleSelection = false
        panel.directoryURL = store.backupsDirectory
        panel.prompt = s.restore
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let url = panel.url else { return }
        guard confirm(s.restoreConfirmTitle, s.restoreConfirmBody, action: s.restore) else { return }
        do {
            try store.restoreBackup(from: url)
        } catch let error as CocoaError where error.code == .fileWriteUnknown {
            warn(s.restoreNoCopy)
        } catch {
            warn(s.restoreFailed)
        }
    }

    /// One Markdown file per note, in a new dated folder inside the folder the user picks.
    static func exportMarkdown() {
        let s = AppSettings.shared.strings
        let store = NoteStore.shared
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = s.exportPrompt
        NSApp.activate(ignoringOtherApps: true)
        guard panel.runModal() == .OK, let parent = panel.url else { return }
        let day = ISO8601DateFormatter.string(from: Date(), timeZone: .current, formatOptions: [.withFullDate])
        var folder = parent.appendingPathComponent("Sticco \(day)", isDirectory: true)
        var n = 2
        while FileManager.default.fileExists(atPath: folder.path) {
            folder = parent.appendingPathComponent("Sticco \(day) \(n)", isDirectory: true)
            n += 1
        }
        do {
            try MarkdownExport.export(store.notes.sorted { $0.updatedAt > $1.updatedAt }, to: folder, untitled: s.untitled) {
                s.stageName(store.stage($0.stageID))
            }
            NSWorkspace.shared.open(folder)
        } catch {
            warn(s.exportFailed, error.localizedDescription)
        }
    }

    /// Copies the notes of Apple's Stickies into Sticco as new notes, after asking. Reads Stickies' own folder when it
    /// can; otherwise the user points at it (or at single notes), which also grants access to another app's container.
    static func importStickies() {
        let s = AppSettings.shared.strings
        let store = NoteStore.shared
        let folder = StickiesImport.folder
        var packages: [URL]
        if let found = try? StickiesImport.packages(in: [folder]) {
            packages = found
        } else {
            let panel = NSOpenPanel()
            panel.canChooseFiles = true
            panel.canChooseDirectories = true
            panel.allowedContentTypes = [.rtfd, .folder]
            panel.allowsMultipleSelection = true
            let containers = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Containers", isDirectory: true)
            panel.directoryURL = FileManager.default.fileExists(atPath: folder.path) ? folder : containers
            panel.message = s.importChoose
            panel.prompt = s.importButton
            NSApp.activate(ignoringOtherApps: true)
            guard panel.runModal() == .OK else { return }
            packages = (try? StickiesImport.packages(in: panel.urls)) ?? []
        }
        guard !packages.isEmpty else { return warn(s.importNone) }
        // Read first, so the question counts the notes that will really arrive.
        let result = StickiesImport.read(packages, stageID: store.stages.first?.id ?? "todo")
        guard !result.notes.isEmpty else { return warn(result.failed > 0 ? s.importFailed : s.importNone) }

        let alert = NSAlert()
        alert.messageText = s.importConfirm(result.notes.count)
        alert.informativeText = s.importConfirmBody
        alert.addButton(withTitle: s.importButton)
        alert.addButton(withTitle: s.cancel).keyEquivalent = "\u{1b}"
        NSApp.activate(ignoringOtherApps: true)
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        store.importNotes(result.notes)
        DashboardRouter.shared.settingsPane = nil
        DashboardRouter.shared.filterRequest = .all
        openDashboard()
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
