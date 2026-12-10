import AppKit
import ServiceManagement

enum AppearanceMode: String, CaseIterable, Identifiable {
    case auto, light, dark
    var id: String { rawValue }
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

    /// The sizes the Bigger / Smaller commands step through.
    nonisolated static let textScales: [Double] = [0.85, 1, 1.15, 1.3, 1.5]

    /// The step `direction` places away from the one nearest to `scale`, staying within the list.
    nonisolated static func textScale(steppedFrom scale: Double, by direction: Int) -> Double {
        let nearest = textScales.indices.min { abs(textScales[$0] - scale) < abs(textScales[$1] - scale) } ?? 1
        return textScales[min(max(nearest + direction, 0), textScales.count - 1)]
    }

    var strings: Strings { language.strings }

    private init() {
        language = AppLanguage(rawValue: defaults.string(forKey: "language") ?? "") ?? .en
        themeID = defaults.string(forKey: "themeID") ?? "default"
        fontThemeID = defaults.string(forKey: "fontThemeID")
        appearance = AppearanceMode(rawValue: defaults.string(forKey: "appearance") ?? "") ?? .auto
        alarmSound = defaults.object(forKey: "alarmSound") as? Bool ?? true
        checkForUpdates = defaults.object(forKey: "checkForUpdates") as? Bool ?? true
        textScale = Self.textScale(steppedFrom: defaults.object(forKey: "textScale") as? Double ?? 1, by: 0)
        showOnAllSpaces = defaults.bool(forKey: "showOnAllSpaces")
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
