import SwiftUI
import AppKit

/// Everything a themed view needs, resolved once per render.
struct ThemeContext {
    let theme: ThemeManifest
    let palette: Palette
    let fontThemeID: String
    let language: AppLanguage
    /// The theme's note style with the user's text size applied.
    let style: NoteStyle
    var s: Strings { language.strings }

    @MainActor
    init(settings: AppSettings, themes: ThemeStore, scheme: ColorScheme) {
        theme = themes.theme(settings.themeID)
        palette = theme.palette(scheme)
        fontThemeID = settings.fontThemeID ?? theme.defaultFontTheme
        language = settings.language
        var scaled = theme.note
        scaled.titleSize *= settings.textScale
        scaled.bodySize *= settings.textScale
        style = scaled
    }

    func font(_ size: Double, _ weight: NSFont.Weight = .regular) -> Font {
        FontKit.font(theme: fontThemeID, size: size, weight: weight, language: language)
    }
    func nsFont(_ size: Double, _ weight: NSFont.Weight = .regular) -> NSFont {
        FontKit.nsFont(theme: fontThemeID, size: size, weight: weight, language: language)
    }
    func stageName(_ stage: Stage) -> String { s.stageName(stage) }
}

/// The system scroll bar style, observable: AppKit only settles it a moment after launch and changes it when a mouse is plugged in.
@MainActor
final class ScrollerStyle: ObservableObject {
    static let shared = ScrollerStyle()
    @Published private(set) var legacy = NSScroller.preferredScrollerStyle == .legacy
    private var token: NSObjectProtocol?

    private init() {
        token = NotificationCenter.default.addObserver(forName: NSScroller.preferredScrollerStyleDidChangeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.legacy = NSScroller.preferredScrollerStyle == .legacy }
        }
    }
}

struct VisualEffectBlur: NSViewRepresentable {
    var material: NSVisualEffectView.Material = .hudWindow
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = material
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ v: NSVisualEffectView, context: Context) { v.material = material }
}

struct NoteBackground: View {
    let style: NoteStyle
    let colors: NoteColors

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: style.cornerRadius, style: .continuous)
        ZStack {
            switch style.shadow {
            case .hard: shape.fill(colors.ink.opaque).offset(x: 4, y: 4)
            case .lip: shape.fill(colors.bg.shaded(0.72)).offset(y: 6)
            default: EmptyView()
            }
            if style.material == .glass {
                // Blur what's behind the window, then tint it lightly so the desktop stays visible.
                VisualEffectBlur(material: .popover).clipShape(shape)
                if #available(macOS 26.0, *) {
                    Color.clear.glassEffect(.regular.tint(colors.bg.color), in: shape)
                } else {
                    shape.fill(colors.bg.color)
                }
                shape.strokeBorder(Color.white.opacity(0.45), lineWidth: 1)
            } else {
                shape.fill(colors.bg.color)
            }
            if style.borderWidth > 0 { shape.strokeBorder(colors.ink.opaque, lineWidth: style.borderWidth) }
        }
    }

    /// Room around the note so a hard/lip shadow stays inside the window.
    static func insets(_ style: NoteStyle) -> EdgeInsets {
        switch style.shadow {
        case .hard: EdgeInsets(top: 0, leading: 0, bottom: 5, trailing: 5)
        case .lip: EdgeInsets(top: 0, leading: 0, bottom: 7, trailing: 0)
        default: EdgeInsets()
        }
    }
}

struct StageBadge: View {
    let style: NoteStyle.StageStyle
    let label: String
    let color: Color
    let ink: Color
    let index: Int
    let count: Int

    var body: some View {
        switch style {
        case .stamp:
            let filled = index == count - 1
            Text(label.uppercased())
                .font(.system(size: 10.5, weight: .bold, design: .monospaced)).tracking(1)
                .lineLimit(1)
                .padding(.horizontal, 6).padding(.vertical, 2)
                .foregroundStyle(filled ? color.onFill : color)
                .background(RoundedRectangle(cornerRadius: 3).fill(filled ? color : color.opacity(0.1)))
                .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(color, style: StrokeStyle(lineWidth: 1.5, dash: index == 0 ? [3, 2] : [])))
                .rotationEffect(.degrees(-3))
        case .pill:
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 6, height: 6)
                Text(label).font(.system(size: 11, weight: .medium)).lineLimit(1)
            }
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Capsule().fill(ink.opacity(0.09)))
        case .bracket:
            HStack(spacing: 6) {
                Text("[ \(label.uppercased()) ]").font(.system(size: 10.5, weight: .bold, design: .monospaced)).tracking(0.6).lineLimit(1)
                    .foregroundStyle(color)
                HStack(spacing: 2) {
                    ForEach(0..<count, id: \.self) { i in
                        Rectangle().fill(i <= index ? color : ink.opacity(0.18)).frame(width: 9, height: 6)
                    }
                }
            }
        case .stepper:
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    ForEach(0..<count, id: \.self) { i in
                        if i > 0 { Rectangle().fill(i <= index ? ink : ink.opacity(0.25)).frame(width: 8, height: i <= index ? 3 : 2) }
                        Circle().fill(i <= index ? ink : ink.opacity(0.25)).frame(width: i == index ? 11 : 7, height: i == index ? 11 : 7)
                    }
                }
                Text(label).font(.system(size: 11, weight: .bold, design: .rounded)).lineLimit(1)
            }
        }
    }
}

/// Titlebar icon button: a 26x22pt click target with a hover/pressed chip; `active` marks a switched-on state (pinned).
struct NoteChromeButtonStyle: ButtonStyle {
    static let slot = CGSize(width: 26, height: 22)
    let ink: Color
    var active = false
    var radius: CGFloat = 6

    func makeBody(configuration: Configuration) -> some View {
        Chip(configuration: configuration, ink: ink, active: active, radius: radius)
    }

    /// The highlight behind an icon, a little narrower than its click target so neighbouring chips never touch.
    static func chip(_ ink: Color, opacity: Double, radius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: radius, style: .continuous).fill(ink.opacity(opacity)).padding(.horizontal, 2)
    }

    private struct Chip: View {
        let configuration: ButtonStyleConfiguration
        let ink: Color
        let active: Bool
        let radius: CGFloat
        @State private var hovering = false

        var body: some View {
            configuration.label
                .frame(width: NoteChromeButtonStyle.slot.width, height: NoteChromeButtonStyle.slot.height)
                .foregroundStyle(active ? ink : ink.opacity(0.6))
                .background(NoteChromeButtonStyle.chip(ink, opacity: configuration.isPressed ? 0.2 : hovering || active ? 0.1 : 0, radius: radius))
                .contentShape(Rectangle())
                .onHover { hovering = $0 }
        }
    }
}

/// Subtitle and stage badge: one row on a shared baseline when both fit, otherwise stacked.
/// The subtitle hugs its text (the gap beside it still drags the window) but never grows past the note.
struct TitleRow: Layout {
    var spacing: CGFloat = 8
    var stackSpacing: CGFloat = 6

    private func metrics(_ subviews: Subviews) -> (title: ViewDimensions, badge: ViewDimensions, ascent: CGFloat) {
        let title = subviews[0].dimensions(in: .unspecified), badge = subviews[1].dimensions(in: .unspecified)
        return (title, badge, max(title[.firstTextBaseline], badge[.firstTextBaseline]))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count == 2 else { return .zero }
        let m = metrics(subviews)
        let natural = m.title.width + spacing + m.badge.width
        let width = proposal.width ?? natural
        let row = m.ascent + max(m.title.height - m.title[.firstTextBaseline], m.badge.height - m.badge[.firstTextBaseline])
        return CGSize(width: width, height: natural <= width ? row : m.title.height + stackSpacing + m.badge.height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count == 2 else { return }
        let m = metrics(subviews)
        let title = ProposedViewSize(width: min(m.title.width, bounds.width), height: m.title.height)
        if m.title.width + spacing + m.badge.width <= bounds.width {
            subviews[0].place(at: CGPoint(x: bounds.minX, y: bounds.minY + m.ascent - m.title[.firstTextBaseline]), proposal: title)
            subviews[1].place(at: CGPoint(x: bounds.maxX - m.badge.width, y: bounds.minY + m.ascent - m.badge[.firstTextBaseline]), proposal: .unspecified)
        } else {
            subviews[0].place(at: bounds.origin, proposal: title)
            // Stacked, a long stage name is capped at the note width as well (its text truncates).
            subviews[1].place(at: CGPoint(x: bounds.minX, y: bounds.minY + m.title.height + stackSpacing),
                              proposal: ProposedViewSize(width: min(m.badge.width, bounds.width), height: m.badge.height))
        }
    }
}

struct CheckBox: View {
    let style: NoteStyle.CheckboxStyle
    let done: Bool
    let ink: Color
    let accent: Color
    let size: Double

    var body: some View {
        let side = style == .chunky ? size + 4 : size
        switch style {
        case .inked:
            RoundedRectangle(cornerRadius: 3).strokeBorder(ink, lineWidth: 1.5)
                .frame(width: side, height: side)
                .overlay(done ? Image(systemName: "checkmark").font(.system(size: side * 0.7, weight: .heavy)).offset(x: 1, y: -1) : nil)
        case .round:
            Circle().strokeBorder(done ? accent : ink.opacity(0.5), lineWidth: 1.3)
                .background(Circle().fill(done ? accent : .clear))
                .frame(width: side, height: side)
                .overlay(done ? Image(systemName: "checkmark").font(.system(size: side * 0.55, weight: .bold)).foregroundStyle(accent.onFill) : nil)
        case .bracket:
            Text(done ? "[x]" : "[ ]").font(.system(size: size * 0.95, weight: .semibold, design: .monospaced))
        case .chunky:
            RoundedRectangle(cornerRadius: 6).fill(done ? ink : ink.opacity(0.14))
                .frame(width: side, height: side)
                .overlay(done ? Image(systemName: "checkmark").font(.system(size: side * 0.55, weight: .black)).foregroundStyle(ink.onFill) : nil)
        }
    }
}

/// Renders a note body: checkboxes are clickable, bullets and plain text follow the theme, web and email addresses are links.
struct NoteLinesView: View {
    let note: Note
    let ctx: ThemeContext
    let ink: Color
    let onToggle: (Int) -> Void
    @Environment(\.openURL) private var openURL

    var body: some View {
        let st = ctx.style
        VStack(alignment: .leading, spacing: 5) {
            ForEach(note.lines) { line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if st.lineNumbers {
                        Text("\(line.id + 1)").font(.system(size: 10.5, design: .monospaced)).foregroundStyle(ink.opacity(0.45))
                            .frame(width: 16, alignment: .trailing)
                    }
                    switch line.kind {
                    case .check(let done):
                        // The padding pair widens the click target by 4pt a side without moving the row.
                        Button { onToggle(line.id) } label: {
                            CheckBox(style: st.checkbox, done: done, ink: ink, accent: ctx.palette.chrome.accent.color, size: st.bodySize + 1)
                                .padding(4).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).padding(-4)
                        // A drawn box has no baseline: sit it on the text line whatever the font's metrics are.
                        .alignmentGuide(.firstTextBaseline) { d in st.checkbox == .bracket ? d[.firstTextBaseline] : d[.bottom] - d.height * 0.2 }
                        .accessibilityLabel(line.text)
                        .accessibilityAddTraits(done ? [.isToggle, .isSelected] : .isToggle)
                        Text(LinkText.attributed(line.text)).strikethrough(done).opacity(done ? 0.55 : 1)
                    case .bullet:
                        Text(st.bullet).frame(width: st.checkbox == .chunky ? 20 : 15)
                        Text(LinkText.attributed(line.text))
                    case .text:
                        Text(LinkText.attributed(line.text.isEmpty ? " " : line.text))
                    }
                }
            }
        }
        .font(ctx.font(st.bodySize))
        // Links take the tint: in the line's own color they read as part of the note, the underline marks them.
        .tint(ink)
        // A click on a link opens it; the note's own tap (start editing) skips that click.
        .environment(\.openURL, OpenURLAction { url in
            LinkClick.opened()
            openURL(url)
            return .handled
        })
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Web addresses (http, https, "www.") and email addresses in a line of a note, as links. The characters never change.
enum LinkText {
    private static let detector = try? NSDataDetector(types: NSTextCheckingResult.CheckingType.link.rawValue)

    /// The ranges of `text` that are links, with the URL each one opens.
    static func links(in text: String) -> [(range: Range<String.Index>, url: URL)] {
        // An address has a dot in it or is written with its scheme ("http://localhost:3000"); most lines have neither,
        // and they skip the detector.
        guard let detector, text.contains(".") || text.contains("://") else { return [] }
        return detector.matches(in: text, range: NSRange(text.startIndex..., in: text)).compactMap { match in
            guard let url = match.url, let range = Range(match.range, in: text) else { return nil }
            switch url.scheme?.lowercased() {
            case "mailto":
                return (range, url)
            case "http", "https":
                // A bare name like "notes.md" also reads as a domain to the detector: only addresses written as links count.
                let written = text[range].lowercased()
                guard ["http://", "https://", "www."].contains(where: written.hasPrefix) else { return nil }
                return endingBeforeCJK(range, url, in: text, detector: detector)
            default:
                return nil
            }
        }
    }

    /// The detector can take Korean, Japanese or Chinese text written right after an address ("https://naver.com에서",
    /// "https://example.comで") into its host, so the link would open a domain that doesn't exist. How far it goes
    /// differs between macOS versions. Such a link ends where that text starts; a host that begins in one of those
    /// scripts ("https://한글.kr") is kept as it is.
    private static func endingBeforeCJK(_ range: Range<String.Index>, _ url: URL, in text: String,
                                           detector: NSDataDetector) -> (range: Range<String.Index>, url: URL)? {
        let written = text[range]
        let scheme = ["https://", "http://"].first { written.lowercased().hasPrefix($0) }?.count ?? 0
        let hostStart = written.index(written.startIndex, offsetBy: scheme)
        let host = written[hostStart...].prefix { !"/?#:".contains($0) }
        guard let cjk = host.firstIndex(where: { $0.unicodeScalars.first.map(isCJK) ?? false }),
              host[..<cjk].contains(".") else { return (range, url) }
        var end = cjk
        while end > hostStart, ".,".contains(text[text.index(before: end)]) { end = text.index(before: end) }
        // The URL comes from the detector again, so a "www." address keeps the scheme the system gives it.
        let trimmed = String(text[range.lowerBound..<end])
        guard let match = detector.firstMatch(in: trimmed, range: NSRange(trimmed.startIndex..., in: trimmed)),
              match.range.length == (trimmed as NSString).length, let fixed = match.url else { return nil }
        return (range.lowerBound..<end, fixed)
    }

    /// Hangul, kana, CJK ideographs and the full-width punctuation written with them.
    private static func isCJK(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0xAC00...0xD7A3, 0x1100...0x11FF, 0x3130...0x318F,   // Hangul
             0x3000...0x30FF, 0x31F0...0x31FF,                     // CJK punctuation, hiragana, katakana
             0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF,     // ideographs
             0xFF00...0xFFEF:                                      // full-width and half-width forms
            true
        default: false
        }
    }

    static func attributed(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        for link in links(in: text) {
            guard let lower = AttributedString.Index(link.range.lowerBound, within: result),
                  let upper = AttributedString.Index(link.range.upperBound, within: result) else { continue }
            result[lower..<upper].link = link.url
            result[lower..<upper].underlineStyle = .single
        }
        return result
    }
}

/// Keeps a click on a link from also starting to edit the note under it, whichever of the two SwiftUI handles first.
@MainActor
enum LinkClick {
    /// When a link in a note was last opened, on the clock `NSEvent.timestamp` uses.
    private static var openedAt: TimeInterval = -.infinity

    static func opened() { openedAt = ProcessInfo.processInfo.systemUptime }

    /// Runs `action` once the current click has been handled, unless that click opened a link.
    static func unlessLinkOpened(_ action: @escaping () -> Void) {
        let click = NSApp.currentEvent?.timestamp ?? ProcessInfo.processInfo.systemUptime
        DispatchQueue.main.async {
            if !openedLink(at: openedAt, click: click) { action() }
        }
    }

    /// A link opened at (or just before, as SwiftUI may run the tap a moment after its event) the click was opened by it.
    nonisolated static func openedLink(at openedAt: TimeInterval, click: TimeInterval) -> Bool { openedAt >= click - 0.25 }
}

/// How an opacity step reads in menus: "100%", "90%" … in the app's language.
enum NoteOpacity {
    static func label(_ value: Double, locale: Locale) -> String {
        value.formatted(.percent.precision(.fractionLength(0)).locale(locale))
    }
}

struct AlarmEditor: View {
    let noteID: UUID
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var settings: AppSettings
    @ObservedObject private var alarms = AlarmScheduler.shared

    var body: some View {
        let s = settings.strings
        let note = store.note(noteID) ?? Note()
        Form {
            Toggle(s.alarm, isOn: Binding(get: { note.alarm.isOn }, set: { store.setAlarm(noteID, on: $0) }))
            // An alarm that is off offers the time it would get when switched on, never one that has passed.
            DatePicker(note.alarm.repeatRule == .never ? s.date : s.time,
                       selection: Binding(get: { note.alarm.isOn ? note.alarm.date : note.alarm.freshDate },
                                          set: { v in store.update(noteID) { $0.alarm.date = v; $0.alarm.isOn = true } }),
                       displayedComponents: note.alarm.repeatRule == .never ? [.date, .hourAndMinute] : [.hourAndMinute])
            Picker(s.repeatLabel, selection: Binding(get: { note.alarm.repeatRule }, set: { store.setAlarmRepeat(noteID, $0) })) {
                ForEach(RepeatRule.allCases) { Text(s.repeatNames[$0] ?? $0.rawValue).tag($0) }
            }
            // With notifications switched off for Sticco an armed alarm would stay silent, so say so here.
            if alarms.denied && note.alarm.isOn {
                VStack(alignment: .leading, spacing: 4) {
                    Label(s.notifyPermission, systemImage: "bell.slash").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button(s.openSystemSettings) { NSWorkspace.shared.open(AlarmScheduler.notificationSettingsURL) }
                        .buttonStyle(.link)
                }
                .font(.footnote)
            }
        }
        .formStyle(.grouped)
        .task(id: note.alarm.isOn) { await alarms.refreshDenied() }
        .environment(\.locale, settings.language.locale)
        .frame(width: 300)
    }
}

enum AlarmText {
    static func label(_ alarm: Alarm, _ language: AppLanguage) -> String {
        let s = language.strings
        let time = DateFormatter()
        time.locale = language.locale
        time.setLocalizedDateFormatFromTemplate("jmm")
        if alarm.repeatRule != .never { return "\(s.repeatNames[alarm.repeatRule] ?? "") \(time.string(from: alarm.date))" }
        let day = DateFormatter()
        day.locale = language.locale
        day.dateStyle = .medium
        day.doesRelativeDateFormatting = true
        return "\(day.string(from: alarm.date)) \(time.string(from: alarm.date))"
    }
}

/// Empty note areas (titlebar, gaps, footer) drag the window. SwiftUI content otherwise swallows the click.
struct WindowDragArea: NSViewRepresentable {
    var onMouseDown: () -> Void = {}
    /// A double-click here does this instead of starting a drag (the title bar collapses the note).
    var onDoubleClick: (() -> Void)?

    final class DragView: NSView {
        var onMouseDown: () -> Void = {}
        var onDoubleClick: (() -> Void)?
        override var mouseDownCanMoveWindow: Bool { true }
        override func mouseDown(with event: NSEvent) {
            onMouseDown()
            window?.makeFirstResponder(nil)
            if event.clickCount == 2, let onDoubleClick { onDoubleClick(); return }
            window?.performDrag(with: event)
        }
    }

    func makeNSView(context: Context) -> DragView { let v = DragView(); updateNSView(v, context: context); return v }
    func updateNSView(_ v: DragView, context: Context) { v.onMouseDown = onMouseDown; v.onDoubleClick = onDoubleClick }
}
