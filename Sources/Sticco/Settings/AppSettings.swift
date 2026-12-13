import AppKit
import ServiceManagement

enum AppearanceMode: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
}

extension AppLanguage {
    /// The first of the user's system languages that Sticco speaks, in their order of preference; English otherwise.
    static func preferred(from languages: [String]) -> AppLanguage {
        for identifier in languages {
            let code = Locale(identifier: identifier).language.languageCode?.identifier ?? identifier
            if let language = AppLanguage(rawValue: code.lowercased()) { return language }
        }
        return .en
    }
}

/// User preferences, persisted in UserDefaults.
@MainActor
final class AppSettings: ObservableObject {
    static let shared = AppSettings()
    private let defaults = UserDefaults.standard

    @Published var language: AppLanguage { didSet { defaults.set(language.rawValue, forKey: "language") } }
    @Published var themeID: String { didSet { defaults.set(themeID, forKey: "themeID") } }
    /// nil = use the theme's default font theme.
    @Published var fontThemeID: String? { didSet { defaults.set(fontThemeID, forKey: "fontThemeID") } }
    @Published var appearance: AppearanceMode { didSet { defaults.set(appearance.rawValue, forKey: "appearance"); applyAppearance() } }
    @Published var alarmSound: Bool { didSet { defaults.set(alarmSound, forKey: "alarmSound") } }
    @Published var checkForUpdates: Bool {
        didSet { defaults.set(checkForUpdates, forKey: "checkForUpdates"); if checkForUpdates { UpdateChecker.shared.check() } }
    }

    /// Scales the title and body text of every note.
    @Published var textScale: Double { didSet { defaults.set(textScale, forKey: "textScale") } }
    /// Stickies follow the user from desktop to desktop instead of staying on the one they were opened on.
    @Published var showOnAllSpaces: Bool { didSet { defaults.set(showOnAllSpaces, forKey: "showOnAllSpaces") } }
    /// The system-wide shortcut for a new sticky; nil = off. Change it with `setNewNoteHotKey`, which registers it first.
    @Published private(set) var newNoteHotKey: HotKey? {
        didSet { defaults.set(HotKey.settingValue(newNoteHotKey), forKey: "newNoteHotKey") }
    }

    /// The sizes the Bigger / Smaller commands step through.
    nonisolated static let textScales: [Double] = [0.85, 1, 1.15, 1.3, 1.5]

    /// The step `direction` places away from the one nearest to `scale`, staying within the list.
    nonisolated static func textScale(steppedFrom scale: Double, by direction: Int) -> Double {
        let nearest = textScales.indices.min { abs(textScales[$0] - scale) < abs(textScales[$1] - scale) } ?? 1
        return textScales[min(max(nearest + direction, 0), textScales.count - 1)]
    }

    var strings: Strings { language.strings }

    /// Preferences any earlier Sticco may have written. One of them, or a notes file, means Sticco has run before.
    nonisolated static let earlierKeys = ["themeID", "fontThemeID", "appearance", "alarmSound", "checkForUpdates", "textScale",
                                          "showOnAllSpaces", "dashboardBoard", "notesHiddenByHideAll",
                                          "NSWindow Frame SticcoDashboard", "SUHasLaunchedBefore"]

    /// `stored` is what UserDefaults holds for Sticco.
    nonisolated static func isFirstLaunch(stored: [String: Any], notesFileExists: Bool) -> Bool {
        !notesFileExists && !earlierKeys.contains { stored[$0] != nil }
    }

    /// The language a first launch picks: a stored choice wins; otherwise a first launch follows the system and someone
    /// updating from a version without this keeps English, as before.
    private static func startingLanguage(_ defaults: UserDefaults) -> AppLanguage {
        if let stored = AppLanguage(rawValue: defaults.string(forKey: "language") ?? "") { return stored }
        let notesFile = NoteStore.supportDirectory.appendingPathComponent("notes.json")
        let first = isFirstLaunch(stored: defaults.dictionaryRepresentation(),
                                  notesFileExists: FileManager.default.fileExists(atPath: notesFile.path))
        let language = first ? AppLanguage.preferred(from: Locale.preferredLanguages) : .en
        // Kept either way, so a later change of the system language doesn't switch the app.
        defaults.set(language.rawValue, forKey: "language")
        return language
    }

    private init() {
        language = Self.startingLanguage(defaults)
        themeID = defaults.string(forKey: "themeID") ?? "default"
        fontThemeID = defaults.string(forKey: "fontThemeID")
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .auto
        alarmSound = defaults.object(forKey: "alarmSound") as? Bool ?? true
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        textScale = Self.textScale(steppedFrom: defaults.object(forKey: "textScale") as? Double ?? 1, by: 0)
        showOnAllSpaces = defaults.bool(forKey: "showOnAllSpaces")
        // Through the wrapper: an optional starts out nil, so a plain assignment here would run didSet and store the
        // default, and "nothing stored = the default" would be lost.
        _newNoteHotKey = Published(initialValue: HotKey.fromSetting(defaults.object(forKey: "newNoteHotKey")))
    }

    /// Registers `hotKey` system-wide and keeps it only if that worked. False when another app holds the combination;
    /// the previous shortcut then stays.
    @discardableResult
    func setNewNoteHotKey(_ hotKey: HotKey?) -> Bool {
        guard GlobalHotKey.apply(hotKey) else { return false }
        newNoteHotKey = hotKey
        return true
    }

    func applyAppearance() {
        switch appearance {
        case .auto: NSApp.appearance = nil
        case .light: NSApp.appearance = NSAppearance(named: .aqua)
        case .dark: NSApp.appearance = NSAppearance(named: .darkAqua)
        }
    }

    var openAtLogin: Bool {
        get { SMAppService.mainApp.status == .enabled }
        set {
            objectWillChange.send()
            if newValue { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
        }
    }
}
