import SwiftUI

enum SettingsPane: String, CaseIterable, Identifiable {
    case general, appearance, stages, about
    var id: String { rawValue }
    var icon: String { ["general": "gearshape.fill", "appearance": "paintpalette.fill", "stages": "list.number", "about": "info"][rawValue]! }
    var tint: Color {
        switch self {
        case .general: Color(red: 0.47, green: 0.47, blue: 0.50)
        case .appearance: Color(red: 0.20, green: 0.45, blue: 0.95)
        case .stages: Color(red: 0.95, green: 0.55, blue: 0.10)
        case .about: Color(red: 0.55, green: 0.40, blue: 0.85)
        }
    }
    func title(_ s: Strings) -> String {
        switch self { case .general: s.general; case .appearance: s.appearance; case .stages: s.stages; case .about: s.about }
    }
}

/// One settings pane, shown inside the dashboard window (design B grouped sections).
struct SettingsPaneView: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var store: NoteStore
    @Environment(\.colorScheme) private var scheme
    @Environment(\.chrome) private var chrome
    @ObservedObject private var alarms = AlarmScheduler.shared
    @State private var lastBackup: Date?
    let pane: SettingsPane

    var body: some View {
        let s = settings.strings
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(pane.title(s)).font(.title2.bold())
                switch pane {
                // Form-like panes keep a narrow column, so a label stays next to its control in a wide window.
                case .general: general.frame(maxWidth: 640, alignment: .leading)
                case .appearance: appearance
                case .stages: StagesSettings().frame(maxWidth: 640, alignment: .leading)
                case .about: about
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .environment(\.locale, settings.language.locale)
        .onAppear { themes.reload() }
    }

    /// Fires when the user comes back to Sticco, e.g. from Finder or System Settings.
    private var activated: NotificationCenter.Publisher {
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
    }

    // MARK: General

    private var general: some View {
        let s = settings.strings
        return VStack(alignment: .leading, spacing: 22) {
            SettingsGroup {
                SettingsRow(s.language) {
                    Picker(s.language, selection: $settings.language) {
                        ForEach(AppLanguage.allCases) { Text($0.nativeName).tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            SettingsGroup {
                SettingsRow(s.openAtLogin) {
                    Toggle(s.openAtLogin, isOn: Binding(get: { settings.openAtLogin }, set: { settings.openAtLogin = $0 }))
                        .toggleStyle(.switch).labelsHidden()
                }
                Divider().padding(.leading, 14)
                SettingsRow(s.allSpaces) {
                    Toggle(s.allSpaces, isOn: $settings.showOnAllSpaces).toggleStyle(.switch).labelsHidden()
                }
                Divider().padding(.leading, 14)
                ShortcutRow()
                Divider().padding(.leading, 14)
                SettingsRow(s.alarmSound) {
                    Picker(s.alarmSound, selection: $settings.alarmSound) {
                        Text(s.soundDefault).tag(true)
                        Text(s.soundNone).tag(false)
                    }
                    .labelsHidden().fixedSize()
                }
                Divider().padding(.leading, 14)
                SettingsRow(s.checkUpdates) {
                    Toggle(s.checkUpdates, isOn: $settings.checkForUpdates).toggleStyle(.switch).labelsHidden()
                }
            }
            SettingsGroup(title: s.backups) {
                SettingsRow(s.lastBackup) {
                    Group {
                        if let lastBackup { Text(lastBackup, format: .relative(presentation: .named)) } else { Text(s.backupNone) }
                    }
                    .foregroundStyle(chrome.secondary.color)
                }
                Divider().padding(.leading, 14)
                HStack(spacing: 8) {
                    Spacer()
                    Button(s.openBackups) {
                        try? FileManager.default.createDirectory(at: store.backupsDirectory, withIntermediateDirectories: true)
                        NSWorkspace.shared.open(store.backupsDirectory)
                    }
                    Button(s.restoreBackup) {
                        AppActions.restoreFromBackup()
                        lastBackup = store.lastBackupDate
                    }
                }
                .padding(.horizontal, 14).padding(.vertical, 10)
            }
            Text(s.backupHint(Backups.keep)).font(.system(size: 11)).foregroundStyle(chrome.secondary.color)
            // Only shown when it applies: with notifications turned off, alarms never reach the user.
            if alarms.denied {
                HStack {
                    Label(s.notifyPermission, systemImage: "bell.slash").font(.system(size: 11)).foregroundStyle(chrome.secondary.color)
                    Spacer()
                    Button(s.openSystemSettings) { NSWorkspace.shared.open(AlarmScheduler.notificationSettingsURL) }
                }
            }
        }
        .task {
            lastBackup = store.lastBackupDate
            await alarms.refreshDenied()
        }
    }

    // MARK: Appearance

    private var appearance: some View {
        let s = settings.strings
        let lang = settings.language
        let currentTheme = themes.theme(settings.themeID)
        return VStack(alignment: .leading, spacing: 22) {
            SettingsGroup(title: s.appearanceMode) {
                HStack(spacing: 18) {
                    ForEach(AppearanceMode.allCases) { mode in
                        let on = settings.appearance == mode
                        Button { settings.appearance = mode } label: {
                            VStack(spacing: 6) {
                                AppearanceThumb(mode: mode)
                                    .overlay(RoundedRectangle(cornerRadius: 8)
                                        .strokeBorder(on ? chrome.accent.color : chrome.separator.color, lineWidth: on ? 2.5 : 1))
                                Text(mode == .auto ? s.auto : mode == .light ? s.light : s.dark).font(.system(size: 12))
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
                .padding(14)
            }
            HStack(alignment: .top, spacing: 20) {
                SettingsGroup(title: s.theme) {
                    TileGrid(minimum: 150, maximum: 200) {
                        ForEach(themes.themes) { theme in
                            let on = theme.id == settings.themeID
                            Button { settings.themeID = theme.id } label: { ThemeTile(theme: theme, selected: on) }
                                .buttonStyle(.plain)
                                .accessibilityLabel(theme.displayName(lang))
                                .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(12)
                }
                VStack(alignment: .leading, spacing: 8) {
                    Text(s.preview).font(.system(size: 12, weight: .semibold)).foregroundStyle(chrome.secondary.color)
                    PreviewNote()
                }
                .frame(width: 230)
            }
            HStack {
                Text(s.themesHint).font(.system(size: 11)).foregroundStyle(chrome.secondary.color)
                Spacer()
                Button(s.openThemesFolder) { NSWorkspace.shared.open(ThemeStore.userThemesDirectory) }
            }
            SettingsGroup(title: s.fontTheme) {
                TileGrid(minimum: 96) {
                    fontTile(id: nil, name: "\(s.themeDefault)", sampleTheme: currentTheme.defaultFontTheme, lang: lang)
                    ForEach(FontTheme.all) { ft in fontTile(id: ft.id, name: s.fontThemeNames[ft.id] ?? ft.id, sampleTheme: ft.id, lang: lang) }
                }
                .padding(12)
                Divider().padding(.leading, 14)
                SettingsRow(s.textSize) {
                    Picker(s.textSize, selection: $settings.textScale) {
                        ForEach(AppSettings.textScales, id: \.self) { Text("\(Int(($0 * 100).rounded()))%").tag($0) }
                    }
                    .pickerStyle(.segmented).labelsHidden().fixedSize()
                }
            }
            HStack {
                Text(s.fontsHint).font(.system(size: 11)).foregroundStyle(chrome.secondary.color)
                Spacer()
                Button(s.openFontsFolder) { NSWorkspace.shared.open(FontKit.userFontsDirectory) }
            }
        }
        // A theme folder dropped in Finder shows up as soon as the user returns.
        .onReceive(activated) { _ in themes.reload() }
    }

    private func fontTile(id: String?, name: String, sampleTheme: String, lang: AppLanguage) -> some View {
        let on = settings.fontThemeID == id
        return Button { settings.fontThemeID = id } label: {
            VStack(spacing: 6) {
                Text("Aa 가 あ").font(FontKit.font(theme: sampleTheme, size: 21, language: lang)).lineLimit(1).minimumScaleFactor(0.7)
                Text(name).font(.system(size: 11)).foregroundStyle(chrome.secondary.color).lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 70)
            .background(RoundedRectangle(cornerRadius: 9).fill(chrome.window.color))
            .overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(on ? chrome.accent.color : chrome.separator.color, lineWidth: on ? 2.5 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    // MARK: About

    private var about: some View {
        let s = settings.strings
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev"
        return VStack(spacing: 10) {
            Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 96, height: 96)
            Text("Sticco").font(.system(size: 28, weight: .heavy, design: .rounded))
            Text("\(s.version) \(version)").foregroundStyle(chrome.secondary.color)
            // Colored inside the label: the dashboard's own foreground style would otherwise paint links as body text.
            Link(destination: URL(string: "https://github.com/tail-s/sticco")!) {
                HStack(spacing: 4) {
                    Text(s.viewSource)
                    Image(systemName: "arrow.up.right").imageScale(.small).accessibilityHidden(true)
                }
                .foregroundStyle(chrome.accent.color)
            }
            if let release = UpdateChecker.shared.latest {
                Link(destination: release.url) {
                    Text(s.updateAvailable(release.version)).font(.headline).foregroundStyle(chrome.accent.color)
                }
                .environment(\.openURL, AppActions.openUpdate)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 30)
    }
}

// MARK: - Building blocks

struct SettingsGroup<Content: View>: View {
    @Environment(\.chrome) private var chrome
    var title: String? = nil
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title { Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(chrome.secondary.color) }
            VStack(alignment: .leading, spacing: 0) { content }
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 10).fill(chrome.card.color))
                .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(chrome.separator.color))
        }
    }
}

/// A wrapping grid of equal-width tiles that evens out its rows, so the last row is never a lone tile
/// when a more balanced split exists (five tiles wrap 3 + 2 rather than 4 + 1).
private struct TileGrid: Layout {
    let minimum: CGFloat
    var maximum: CGFloat = .infinity
    var spacing: CGFloat = 10

    private func arrange(_ subviews: Subviews, in width: CGFloat) -> (columns: Int, tile: CGFloat, rows: [CGFloat]) {
        let fit = max(1, Int((width + spacing) / (minimum + spacing)))
        let rowCount = max(1, (subviews.count + fit - 1) / fit)
        let columns = max(1, (subviews.count + rowCount - 1) / rowCount)
        let tile = min(maximum, max(0, (width - spacing * CGFloat(columns - 1)) / CGFloat(columns)))
        let rows = stride(from: 0, to: subviews.count, by: columns).map { start in
            subviews[start..<min(start + columns, subviews.count)]
                .map { $0.sizeThatFits(ProposedViewSize(width: tile, height: nil)).height }.max() ?? 0
        }
        return (columns, tile, rows)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        // Without a real width to wrap in (nil or infinite), report a single row.
        let single = (maximum.isFinite ? maximum : minimum) * CGFloat(subviews.count) + spacing * CGFloat(max(0, subviews.count - 1))
        let grid = arrange(subviews, in: proposal.width.flatMap { $0.isFinite ? $0 : nil } ?? single)
        return CGSize(width: grid.tile * CGFloat(grid.columns) + spacing * CGFloat(grid.columns - 1),
                      height: grid.rows.reduce(0, +) + spacing * CGFloat(max(0, grid.rows.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let grid = arrange(subviews, in: bounds.width)
        var y = bounds.minY
        for (row, height) in grid.rows.enumerated() {
            for (column, subview) in subviews[(row * grid.columns)..<min((row + 1) * grid.columns, subviews.count)].enumerated() {
                subview.place(at: CGPoint(x: bounds.minX + CGFloat(column) * (grid.tile + spacing), y: y),
                              proposal: ProposedViewSize(width: grid.tile, height: height))
            }
            y += height + spacing
        }
    }
}

struct SettingsRow<Control: View>: View {
    let label: String
    @ViewBuilder var control: Control
    init(_ label: String, @ViewBuilder control: () -> Control) { self.label = label; self.control = control() }

    var body: some View {
        HStack {
            Text(label)
            Spacer(minLength: 12)
            control
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
    }
}

/// The new-note shortcut: a button that shows it and, when clicked, records the next key press as the new one.
private struct ShortcutRow: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.chrome) private var chrome
    @StateObject private var recorder = ShortcutRecorder()

    var body: some View {
        let s = settings.strings
        let shown = settings.newNoteHotKey?.display ?? s.alarmOff
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text(s.newNoteShortcut)
                Spacer(minLength: 12)
                if settings.newNoteHotKey != .default, !recorder.recording {
                    Button(s.shortcutDefault) { recorder.message = settings.setNewNoteHotKey(.default) ? nil : .taken }
                        .controlSize(.small)
                }
                Button { recorder.recording ? recorder.cancel() : recorder.start() } label: {
                    Text(recorder.recording ? s.shortcutRecording : shown)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(recorder.recording ? chrome.secondary.color : chrome.text.color)
                        .frame(minWidth: 56)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 5).fill(Color.secondary.opacity(0.15)))
                        .overlay(RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(recorder.recording ? chrome.accent.color : .clear, lineWidth: 1.5))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .background(GeometryReader { proxy in
                    Color.clear.onChange(of: proxy.frame(in: .global), initial: true) { _, frame in recorder.buttonFrame = frame }
                })
                .help(s.shortcutHint)
                .accessibilityLabel(s.newNoteShortcut)
                .accessibilityValue(recorder.recording ? s.shortcutRecording : shown)
            }
            Group {
                switch recorder.message {
                case .taken?: Label(s.shortcutTaken, systemImage: "exclamationmark.triangle.fill")
                case .needsModifier?: Label(s.shortcutNeedsModifier, systemImage: "exclamationmark.triangle.fill")
                case nil: Text(s.shortcutHint)
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(recorder.message == nil ? chrome.secondary.color : chrome.text.color)
            .symbolRenderingMode(.multicolor)
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 14).padding(.vertical, 10)
        // A shortcut that couldn't be registered at launch is shown as taken.
        .onAppear { if GlobalHotKey.applied, settings.newNoteHotKey != GlobalHotKey.current { recorder.message = .taken } }
        .onDisappear { recorder.cancel() }
    }
}

/// Captures the next key press for the new-note shortcut with a local event monitor. The global shortcut is suspended
/// meanwhile, so pressing it records it instead of making a note. Esc, a click elsewhere or leaving the window cancels.
@MainActor
private final class ShortcutRecorder: ObservableObject {
    enum Message { case taken, needsModifier }
    @Published private(set) var recording = false
    @Published var message: Message?
    /// The recorder button's frame in SwiftUI's global space, which is the window's content view, top-left origin.
    var buttonFrame: CGRect = .zero
    private weak var window: NSWindow?
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []

    func start() {
        guard !recording else { return }
        recording = true
        message = nil
        window = NSApp.keyWindow
        GlobalHotKey.suspend()
        if let keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown, handler: { [weak self] event in
            self?.record(event)
            return nil
        }) { monitors.append(keys) }
        if let clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown], handler: { [weak self] event in
            // A click on the recorder itself is left to its button, which cancels.
            if let self, !self.isOnButton(event) { self.cancel() }
            return event
        }) { monitors.append(clicks) }
        for name in [NSWindow.didResignKeyNotification, NSApplication.didResignActiveNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.cancel() }
            })
        }
    }

    /// Stops without a change; the previous shortcut is registered again.
    func cancel() {
        guard recording else { return }
        stop()
        GlobalHotKey.resume()
    }

    private func stop() {
        monitors.forEach(NSEvent.removeMonitor)
        observers.forEach(NotificationCenter.default.removeObserver)
        monitors = []
        observers = []
        recording = false
        // A warning about a key typed while recording ends with it; the hint comes back.
        message = nil
    }

    private func record(_ event: NSEvent) {
        switch HotKey.recorded(keyCode: UInt32(event.keyCode), modifiers: HotKey.carbonModifiers(event.modifierFlags)) {
        case .cancel: cancel()
        case .needsModifier: message = .needsModifier
        case .turnOff:
            stop()
            AppSettings.shared.setNewNoteHotKey(nil)
        case .hotKey(let hotKey):
            stop()
            message = AppSettings.shared.setNewNoteHotKey(hotKey) ? nil : .taken
        }
    }

    private func isOnButton(_ event: NSEvent) -> Bool {
        guard let window, event.window === window, let content = window.contentView else { return false }
        return buttonFrame.contains(content.convert(event.locationInWindow, from: nil))
    }
}

private struct AppearanceThumb: View {
    let mode: AppearanceMode
    var body: some View {
        let light = Color(white: 0.95), dark = Color(white: 0.18)
        ZStack(alignment: .topLeading) {
            switch mode {
            case .light: light
            case .dark: dark
            case .auto: HStack(spacing: 0) { light; dark }
            }
            RoundedRectangle(cornerRadius: 3).fill(Color(red: 1, green: 0.85, blue: 0.35)).frame(width: 30, height: 26).offset(x: 12, y: 12)
            RoundedRectangle(cornerRadius: 3).fill(Color(red: 0.72, green: 0.64, blue: 0.98)).frame(width: 30, height: 26).offset(x: 48, y: 22)
        }
        .frame(width: 96, height: 62)
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

/// A sticky drawn with the current theme, font theme, language and appearance.
private struct PreviewNote: View {
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var themes: ThemeStore
    @EnvironmentObject var store: NoteStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ctx = ThemeContext(settings: settings, themes: themes, scheme: scheme)
        let st = ctx.style
        let colors = ctx.palette.note(.yellow)
        let ink = colors.ink.color
        let stage = store.stages.count > 1 ? store.stages[1] : store.stage("doing")
        let index = store.stages.firstIndex(of: stage) ?? 1
        var sample = Note()
        sample.body = ctx.s.sampleBody
        sample.alarm.isOn = true
        return VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 6) {
                Text(ctx.s.sampleTitle).font(ctx.font(st.titleSize, .bold)).lineLimit(2)
                StageBadge(style: st.stage, label: ctx.stageName(stage), color: ctx.palette.stage(stage), ink: ink,
                           index: index, count: store.stages.count)
            }
            NoteLinesView(note: sample, ctx: ctx, ink: ink) { _ in }
            Label(AlarmText.label(sample.alarm, ctx.language), systemImage: "bell.fill").font(.system(size: 11, weight: .medium)).opacity(0.75)
        }
        .foregroundStyle(ink)
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SampleBackground(style: st, colors: colors))
        .padding(NoteBackground.insets(st))
    }
}

/// The note background for the theme tiles and the preview. Glass needs the desktop behind it, which the opaque
/// dashboard can't give, so its tint is drawn over a stand-in wallpaper instead of being flattened to a solid color.
private struct SampleBackground: View {
    let style: NoteStyle
    let colors: NoteColors
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if style.material == .glass {
            let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
            // Same layers as NoteBackground, so a glass theme with a hard/lip shadow or a border previews truthfully.
            ZStack {
                switch style.shadow {
                case .hard: shape.fill(colors.ink.opaque).offset(x: 4, y: 4)
                case .lip: shape.fill(colors.bg.shaded(0.72)).offset(y: 6)
                default: EmptyView()
                }
                ZStack {
                    scheme == .dark ? Color.black : Color.white
                    LinearGradient(colors: [Color(red: 0.36, green: 0.62, blue: 0.98), Color(red: 0.78, green: 0.52, blue: 0.95),
                                            Color(red: 1, green: 0.72, blue: 0.45)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        .opacity(scheme == .dark ? 0.55 : 0.8)
                    colors.bg.color
                }
                .clipShape(shape)
                shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
                if style.borderWidth > 0 { shape.strokeBorder(colors.ink.opaque, lineWidth: style.borderWidth) }
            }
        } else {
            NoteBackground(style: style, colors: NoteColors(bg: HexColor(String(colors.bg.hex.prefix(7))), ink: colors.ink))
        }
    }
}

/// A miniature sticky drawn with a theme's own components.
struct ThemeTile: View {
    let theme: ThemeManifest
    let selected: Bool
    @EnvironmentObject var settings: AppSettings
    @Environment(\.colorScheme) private var scheme
    @Environment(\.chrome) private var chrome

    var body: some View {
        let pal = theme.palette(scheme)
        let colors = pal.note(.yellow)
        let ink = colors.ink.color
        return VStack(spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                // The scale shrinks the drawing only, so the badge keeps its natural width outside the row's layout
                // instead of being cut to "…" by a row that still measures it at full size.
                StageBadge(style: theme.note.stage, label: settings.strings.stageNames["doing"] ?? "", color: pal.stage(Stage.defaults[1]),
                           ink: ink, index: 1, count: 3)
                    .fixedSize().frame(width: 0, alignment: .leading)
                    .scaleEffect(0.8, anchor: .leading)
                HStack(spacing: 5) {
                    CheckBox(style: theme.note.checkbox, done: true, ink: ink, accent: pal.chrome.accent.color, size: 10)
                    RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.3)).frame(height: 4)
                }
                HStack(spacing: 5) {
                    CheckBox(style: theme.note.checkbox, done: false, ink: ink, accent: pal.chrome.accent.color, size: 10)
                    RoundedRectangle(cornerRadius: 2).fill(ink.opacity(0.3)).frame(width: 34, height: 4)
                }
            }
            .foregroundStyle(ink)
            .padding(9)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .topLeading)
            .background(SampleBackground(style: theme.note, colors: colors))
            .padding(NoteBackground.insets(theme.note))
            Text(theme.displayName(settings.language)).font(.system(size: 12, weight: selected ? .semibold : .regular))
        }
        .padding(6)
        .background(RoundedRectangle(cornerRadius: 10).strokeBorder(selected ? chrome.accent.color : .clear, lineWidth: 2.5))
        .contentShape(Rectangle())
    }
}

struct StagesSettings: View {
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let ctx = ThemeContext(settings: settings, themes: themes, scheme: scheme)
        let s = ctx.s
        SettingsGroup {
            ForEach(Array(store.stages.enumerated()), id: \.element.id) { i, stage in
                HStack(spacing: 10) {
                    Circle().fill(ctx.palette.stage(stage)).frame(width: 8, height: 8)
                    TextField(s.stageNames[stage.id] ?? s.newStageName, text: Binding(
                        get: { stage.customName ?? s.stageNames[stage.id] ?? stage.id },
                        set: { v in edit(i) { $0.customName = (v == s.stageNames[stage.id]) ? nil : v } }))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 280)
                    .accessibilityLabel("\(s.stage) \(i + 1)")
                    Spacer(minLength: 12)
                    rowButton("chevron.up", s.moveUp, enabled: i > 0) { move(i, -1) }
                    rowButton("chevron.down", s.moveDown, enabled: i < store.stages.count - 1) { move(i, 1) }
                    rowButton("minus.circle", s.removeStage, enabled: store.stages.count > 1, role: .destructive) { remove(i, ctx) }
                }
                .buttonStyle(.borderless)
                .padding(.horizontal, 14).padding(.vertical, 8)
                Divider().padding(.leading, 14)
            }
            Button { add() } label: { Label(s.addStage, systemImage: "plus") }
                .buttonStyle(.borderless)
                .padding(.horizontal, 14).padding(.vertical, 10)
        }
    }

    /// Icon-only button with a 24pt hit area; its name is both the tooltip and what VoiceOver reads.
    /// A disabled one is dimmed by hand, because the dashboard's own text color hides the system's disabled look.
    private func rowButton(_ icon: String, _ name: String, enabled: Bool, role: ButtonRole? = nil,
                           action: @escaping () -> Void) -> some View {
        Button(role: role, action: action) { Image(systemName: icon).frame(width: 24, height: 24).contentShape(Rectangle()) }
            .disabled(!enabled).opacity(enabled ? 1 : 0.3)
            .help(name).accessibilityLabel(name)
    }

    private func edit(_ i: Int, _ f: (inout Stage) -> Void) {
        var list = store.stages; f(&list[i]); store.setStages(list)
    }
    private func move(_ i: Int, _ d: Int) {
        var list = store.stages; list.swapAt(i, i + d); store.setStages(list)
    }
    /// The notes of a removed stage move to the first remaining one and can't be told apart afterwards, so ask first.
    private func remove(_ i: Int, _ ctx: ThemeContext) {
        var list = store.stages
        let removed = list.remove(at: i)
        let count = store.notes.filter { $0.stageID == removed.id }.count
        guard count == 0 || AppActions.confirm(ctx.s.removeStage(ctx.stageName(removed)),
                                               ctx.s.removeStageBody(count: count, target: ctx.stageName(list[0])),
                                               action: ctx.s.removeStage) else { return }
        store.setStages(list)
    }
    private func add() {
        var list = store.stages
        list.insert(Stage(id: "stage-\(UUID().uuidString.prefix(8))", customName: settings.strings.newStageName, tone: .custom),
                    at: max(0, list.count - 1))
        store.setStages(list)
    }
}
