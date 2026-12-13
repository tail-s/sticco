import SwiftUI

/// The content of one sticky window.
struct NoteView: View {
    let noteID: UUID
    @EnvironmentObject var store: NoteStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var themes: ThemeStore
    @Environment(\.colorScheme) private var scheme
    @State private var editing = false
    @State private var showAlarm = false
    @State private var menuHover = false
    @ObservedObject private var scrollers = ScrollerStyle.shared
    @FocusState private var titleFocused: Bool

    var body: some View {
        if let note = store.note(noteID) {
            let ctx = ThemeContext(settings: settings, themes: themes, scheme: scheme)
            content(note, ctx)
                .padding(NoteBackground.insets(ctx.style))
                // Collapsed, the note is as tall as its title bar and subtitle, and its window follows that height.
                .fixedSize(horizontal: false, vertical: note.isCollapsed)
                .background {
                    if note.isCollapsed {
                        GeometryReader { geo in
                            Color.clear
                                .onAppear { NoteWindowManager.shared.collapsedContentHeight(noteID, geo.size.height) }
                                .onChange(of: geo.size.height) { _, height in NoteWindowManager.shared.collapsedContentHeight(noteID, height) }
                        }
                    }
                }
                // Drawn from the top while the window catches up with a change of height.
                .frame(maxHeight: .infinity, alignment: .top)
                .environment(\.locale, ctx.language.locale)
                .onAppear {
                    if NoteWindowManager.shared.takeFocusRequest(noteID) { DispatchQueue.main.async { titleFocused = true } }
                }
                .onChange(of: note.isCollapsed) { _, collapsed in if collapsed { editing = false } }
        }
    }

    private func content(_ note: Note, _ ctx: ThemeContext) -> some View {
        let st = ctx.style
        let colors = ctx.palette.note(note.color)
        let ink = colors.ink.color
        let stage = store.stage(note.stageID)
        let stageIndex = store.stages.firstIndex(of: stage) ?? 0
        // System-drawn controls (switch, placeholder, caret) follow the note's ink, not the Mac's appearance:
        // Pop keeps bright notes in dark mode and has a dark one in light mode.
        let surface: ColorScheme = colors.ink.isDark ? .light : .dark
        // An always-visible scroll bar would cut an opaque system track through the note.
        let indicators: ScrollIndicatorVisibility = scrollers.legacy ? .never : .automatic

        return VStack(alignment: .leading, spacing: 0) {
            titlebar(note, ctx, colors)

            TitleRow { titleField(note, ctx).environment(\.colorScheme, surface); stageButton(ctx, stage, stageIndex, ink) }
                .padding(.horizontal, 14).padding(.top, 4).padding(.bottom, 8)

            if !note.isCollapsed {
                expandedContent(note, ctx, ink: ink, surface: surface, indicators: indicators)
            }
        }
        .foregroundStyle(ink)
        .tint(ctx.palette.chrome.accent.color)
        .background(ZStack {
            NoteBackground(style: st, colors: colors)
            WindowDragArea(onMouseDown: { editing = false })
        })
        // Leaving the note (another window or app) ends editing.
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didResignKeyNotification)) { n in
            if (n.object as? NoteWindow)?.noteID == noteID { editing = false }
        }
    }

    /// Progress bar, body and footer: everything a collapsed note hides.
    @ViewBuilder
    private func expandedContent(_ note: Note, _ ctx: ThemeContext, ink: Color, surface: ColorScheme,
                                 indicators: ScrollIndicatorVisibility) -> some View {
        let st = ctx.style
        let progress = note.checklist
        Group {
            if st.progressBar && progress.total > 0 {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(ink.opacity(0.15))
                        Capsule().fill(ink).frame(width: geo.size.width * CGFloat(progress.done) / CGFloat(progress.total))
                    }
                }
                .frame(height: 8).padding(.horizontal, 14).padding(.bottom, 10)
            }

            Group {
                if editing {
                    // 9 + the text view's own 5pt inset puts the text where the rendered lines are.
                    BodyEditor(text: binding(\.body), font: ctx.nsFont(st.bodySize), color: NSColor(ink), surface: surface,
                               showsScroller: !scrollers.legacy) { editing = false }
                        .padding(.horizontal, 9)
                } else {
                    // The whole body area starts editing, not just the lines of text in it.
                    GeometryReader { geo in
                        ScrollView {
                            Group {
                                if note.body.isEmpty {
                                    Text(ctx.s.bodyHint).font(ctx.font(st.bodySize)).opacity(0.5)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                } else {
                                    NoteLinesView(note: note, ctx: ctx, ink: ink) { store.toggleCheck(noteID, line: $0) }
                                }
                            }
                            .padding(.horizontal, 14)
                            .frame(maxWidth: .infinity, minHeight: geo.size.height, alignment: .topLeading)
                            .contentShape(Rectangle())
                            .onTapGesture { LinkClick.unlessLinkOpened { editing = true } }
                        }
                        .scrollIndicators(indicators)
                    }
                }
            }
            .frame(maxHeight: .infinity, alignment: .top)

            footer(note, ctx, ink, surface)
        }
    }

    // MARK: Pieces

    private func titleField(_ note: Note, _ ctx: ThemeContext) -> some View {
        // Collapsed without a subtitle, the body's first line tells the note apart.
        let firstLine = note.isCollapsed
            ? note.lines.lazy.map { $0.text.trimmingCharacters(in: .whitespaces) }.first { !$0.isEmpty } : nil
        return TextField(firstLine ?? ctx.s.titlePlaceholder, text: binding(\.title))
            .textFieldStyle(.plain)
            .focused($titleFocused)
            // Return in the subtitle continues in the body (not in a collapsed note). Deferred so an IME commits its text first.
            .onSubmit { DispatchQueue.main.async { if store.note(noteID)?.isCollapsed != true { editing = true } } }
            .font(ctx.font(ctx.style.titleSize, .bold))
            // TitleRow caps the field at the note's width: at rest a longer subtitle ends in an ellipsis.
            .truncationMode(.tail)
    }

    private func stageButton(_ ctx: ThemeContext, _ stage: Stage, _ index: Int, _ ink: Color) -> some View {
        Button { store.cycleStage(noteID) } label: {
            StageBadge(style: ctx.style.stage, label: ctx.stageName(stage), color: ctx.palette.stage(stage),
                       ink: ink, index: index, count: store.stages.count)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: false, vertical: true)
        .help(ctx.s.stage)
        .contextMenu { stageMenu(ctx) }
    }

    private func titlebar(_ note: Note, _ ctx: ThemeContext, _ colors: NoteColors) -> some View {
        let st = ctx.style
        let ink = colors.ink.color
        // Hover chips echo the note's corners: square in Ink, round in Pop.
        let radius = min(st.cornerRadius / 2, 11)
        let chrome = NoteChromeButtonStyle(ink: ink, radius: radius)
        return HStack(spacing: 0) {
            if st.titlebar == .bar {
                Rectangle().fill((colors.swatch ?? colors.bg).opaque).frame(width: 10, height: 10)
                    .overlay(Rectangle().strokeBorder(ink, lineWidth: 1))
                    .padding(.leading, 7)
            }
            if st.titlebar == .compact { closeButton(ctx).buttonStyle(chrome) }
            Spacer()
            Button { store.update(noteID) { $0.keepOnTop.toggle() } } label: {
                Image(systemName: note.keepOnTop ? "pin.fill" : "pin")
            }
            .buttonStyle(NoteChromeButtonStyle(ink: ink, active: note.keepOnTop, radius: radius))
            .help(ctx.s.keepOnTop)
            .accessibilityLabel(ctx.s.keepOnTop)
            .accessibilityValue(note.keepOnTop ? ctx.s.alarmOn : ctx.s.alarmOff)
            Menu {
                Picker(ctx.s.color, selection: binding(\.color)) {
                    ForEach(NoteColor.allCases) { Text(ctx.s.colorNames[$0] ?? $0.rawValue).tag($0) }
                }
                Picker(ctx.s.stage, selection: binding(\.stageID)) {
                    ForEach(store.stages) { Text(ctx.stageName($0)).tag($0.id) }
                }
                Picker(ctx.s.opacity, selection: binding(\.opacity)) {
                    ForEach(Note.opacities, id: \.self) { Text(NoteOpacity.label($0, locale: ctx.language.locale)).tag($0) }
                }
                Button(note.isCollapsed ? ctx.s.expand : ctx.s.collapse) { toggleCollapsed(note) }
                Divider()
                Button(ctx.s.dashboard) { AppActions.openDashboard() }
                Button(ctx.s.delete, role: .destructive) { AppActions.deleteNote(noteID) }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: NoteChromeButtonStyle.slot.width, height: NoteChromeButtonStyle.slot.height).contentShape(Rectangle())
            }
            // A plain button menu draws its label in the note's ink like its neighbours; the hover chip is added by hand.
            .menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize()
            .background(NoteChromeButtonStyle.chip(ink, opacity: menuHover ? 0.1 : 0, radius: radius))
            .onHover { menuHover = $0 }
            .help(ctx.s.more)
            .accessibilityLabel(ctx.s.more)
            if st.titlebar != .compact { closeButton(ctx).buttonStyle(chrome) }
        }
        .font(.system(size: 11, weight: .semibold))
        .foregroundStyle(ink.opacity(0.6))
        .padding(.horizontal, 5)
        // The compact bar keeps the slightly wider right margin its menu has always had.
        .padding(.trailing, st.titlebar == .compact ? 4 : 0)
        .frame(height: 26)
        .background(ZStack {
            titlebarBackground(st, colors)
            // The empty part of the bar drags the note like the rest of it; a double-click collapses or expands it.
            WindowDragArea(onMouseDown: { editing = false }, onDoubleClick: { toggleCollapsed(note) })
        })
    }

    private func toggleCollapsed(_ note: Note) {
        editing = false
        NoteWindowManager.shared.setCollapsed(noteID, !note.isCollapsed)
    }

    @ViewBuilder
    private func titlebarBackground(_ st: NoteStyle, _ colors: NoteColors) -> some View {
        switch st.titlebar {
        case .strip:
            UnevenRoundedRectangle(topLeadingRadius: st.cornerRadius, topTrailingRadius: st.cornerRadius, style: .continuous)
                .fill(colors.bg.shaded(0.93))
        case .bar:
            VStack(spacing: 0) { Spacer(); Rectangle().fill(colors.ink.opaque).frame(height: 1) }
        default: Color.clear
        }
    }

    private func closeButton(_ ctx: ThemeContext) -> some View {
        Button { NoteWindowManager.shared.close(noteID) } label: { Image(systemName: "xmark") }
            .help(ctx.s.closeSticky)
            .accessibilityLabel(ctx.s.closeSticky)
    }

    @ViewBuilder
    private func stageMenu(_ ctx: ThemeContext) -> some View {
        ForEach(store.stages) { stage in
            Button(ctx.stageName(stage)) { store.update(noteID) { $0.stageID = stage.id } }
        }
    }

    private func footer(_ note: Note, _ ctx: ThemeContext, _ ink: Color, _ surface: ColorScheme) -> some View {
        let progress = note.checklist
        return HStack(spacing: 8) {
            // Re-checked every minute: the day word stays right and the bell is struck out when a one-off alarm's time passes.
            TimelineView(.everyMinute) { _ in
                let passed = note.alarm.isOn && note.alarm.isExpired
                let label = note.alarm.isOn ? AlarmText.label(note.alarm, ctx.language) : ctx.s.alarm
                Button { showAlarm.toggle() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: !note.alarm.isOn ? "bell" : passed ? "bell.slash" : "bell.fill")
                        Text(label).lineLimit(1).strikethrough(passed)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(passed ? "\(label) – \(ctx.s.alarmPassed)" : label)
                .accessibilityValue(passed ? ctx.s.alarmPassed : "")
            }
            .popover(isPresented: $showAlarm, arrowEdge: .bottom) {
                AlarmEditor(noteID: noteID).environmentObject(store).environmentObject(settings)
            }
            // Switching on a one-off alarm whose time has passed moves it to the next full hour; show the editor to confirm it.
            Toggle(ctx.s.alarm, isOn: Binding(get: { note.alarm.isOn }, set: { on in
                let stale = on && note.alarm.isExpired
                store.setAlarm(noteID, on: on)
                if stale { showAlarm = true }
            }))
            .toggleStyle(.switch).controlSize(.mini).labelsHidden()
            .environment(\.colorScheme, surface)
            .help("\(ctx.s.alarm): \(note.alarm.isOn ? ctx.s.alarmOn : ctx.s.alarmOff)")
            Spacer(minLength: 4)
            if progress.total > 0 && !ctx.style.progressBar {
                Text("\(progress.done)/\(progress.total)").monospacedDigit().help(ctx.s.progress(progress.done, progress.total))
            }
        }
        .font(.system(size: 11.5, weight: .medium))
        .foregroundStyle(ink.opacity(0.75))
        .padding(.horizontal, 14).padding(.vertical, 9)
    }

    private func binding<T>(_ kp: WritableKeyPath<Note, T>) -> Binding<T> {
        Binding(get: { store.note(noteID)?[keyPath: kp] ?? Note()[keyPath: kp] },
                set: { v in store.update(noteID) { $0[keyPath: kp] = v } })
    }
}
