import AppKit
import Combine
import UserNotifications

/// Mirrors every note's alarm into UNUserNotificationCenter. Requests are rebuilt from the store on each change.
@MainActor
final class AlarmScheduler: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = AlarmScheduler()
    private var bag = Set<AnyCancellable>()
    /// The notes whose alarm was on at the last sync, to tell when one is switched off.
    private var armed = Set<String>()
    private let prefix = "sticco.alarm."
    private let snoozePrefix = "sticco.snooze."
    private nonisolated static let category = "sticco.alarm"
    private nonisolated static let snoozeAction = "sticco.snooze"
    private nonisolated static let doneAction = "sticco.done"
    nonisolated static let snoozeMinutes = 10

    /// True while macOS will not deliver Sticco's alarms. The one source for every "notifications are off" hint.
    @Published private(set) var denied = false
    /// System Settings > Notifications, where Sticco's notifications are switched back on.
    nonisolated static let notificationSettingsURL = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!

    /// Notifications need a real app bundle; `swift run` has none.
    private var center: UNUserNotificationCenter? {
        Bundle.main.bundleIdentifier == nil ? nil : UNUserNotificationCenter.current()
    }

    func start() {
        center?.delegate = self
        registerActions()
        armed = Set(NoteStore.shared.notes.filter { $0.alarm.isOn }.map { $0.id.uuidString })
        // The buttons and the "Untitled" fallback on a notification are in the app's language.
        AppSettings.shared.$language.dropFirst().receive(on: RunLoop.main)
            .sink { [weak self] _ in
                self?.registerActions()
                self?.sync(NoteStore.shared.notes)
            }
            .store(in: &bag)
        NoteStore.shared.$notes
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] notes in self?.sync(notes) }
            .store(in: &bag)
        // Re-checked whenever Sticco comes forward again, e.g. back from System Settings.
        NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in Task { @MainActor in await self?.refreshDenied() } }
            .store(in: &bag)
        Task { await refreshDenied() }
    }

    func refreshDenied() async {
        let now = await notificationsDenied()
        if now != denied { denied = now }
    }

    /// The two buttons on an alarm: remind again shortly, or mark the note as done.
    private func registerActions() {
        guard let center else { return }
        let s = AppSettings.shared.strings
        let snooze = UNNotificationAction(identifier: Self.snoozeAction, title: s.alarmSnooze(Self.snoozeMinutes), options: [])
        let done = UNNotificationAction(identifier: Self.doneAction, title: s.alarmDone, options: [])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.category, actions: [snooze, done], intentIdentifiers: [])])
    }

    /// One extra notification a few minutes from now, whatever the alarm's own schedule is.
    func snooze(_ id: UUID) {
        guard let center, let note = NoteStore.shared.note(id) else { return }
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(Self.snoozeMinutes * 60), repeats: false)
        center.add(UNNotificationRequest(identifier: snoozePrefix + id.uuidString, content: content(for: note), trigger: trigger))
    }

    func requestAuthorization() {
        // Answering the permission prompt does not bring Sticco forward again, so the answer is picked up here.
        center?.requestAuthorization(options: [.alert, .sound]) { _, _ in
            Task { @MainActor in await AlarmScheduler.shared.refreshDenied() }
        }
    }

    private func notificationsDenied() async -> Bool {
        guard let center else { return false }
        return await center.notificationSettings().authorizationStatus == .denied
    }

    func sync(_ notes: [Note]) {
        guard let center else { return }
        if notes.contains(where: { $0.alarm.isOn }) { requestAuthorization() }
        let prefix = self.prefix, snoozePrefix = self.snoozePrefix
        let requests = notes.filter { $0.alarm.isOn }.flatMap(makeRequests)
        // A snoozed reminder goes away with its alarm: when the note is deleted, marked done or its alarm is switched off.
        // One asked for while the alarm was already off stays: the user asked for it.
        let nowArmed = Set(notes.filter { $0.alarm.isOn }.map { $0.id.uuidString })
        let disarmed = armed.subtracting(nowArmed), existing = Set(notes.map { $0.id.uuidString })
        armed = nowArmed
        center.getPendingNotificationRequests { pending in
            let stale = pending.map(\.identifier).filter { id in
                if id.hasPrefix(prefix) { return true }
                guard id.hasPrefix(snoozePrefix) else { return false }
                let note = String(id.dropFirst(snoozePrefix.count))
                return disarmed.contains(note) || !existing.contains(note)
            }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            for r in requests { center.add(r) }
        }
    }

    private func content(for note: Note) -> UNNotificationContent {
        let s = AppSettings.shared.strings
        let content = UNMutableNotificationContent()
        content.title = note.title.isEmpty ? s.untitled : note.title
        content.body = note.lines.map(\.text).filter { !$0.isEmpty }.prefix(3).joined(separator: "\n")
        content.sound = AppSettings.shared.alarmSound ? .default : nil
        content.userInfo = ["noteID": note.id.uuidString]
        content.threadIdentifier = note.id.uuidString
        content.categoryIdentifier = Self.category
        return content
    }

    private func makeRequests(_ note: Note) -> [UNNotificationRequest] {
        let content = content(for: note)

        let cal = Calendar.current
        let hm = cal.dateComponents([.hour, .minute], from: note.alarm.date)
        var triggers: [UNCalendarNotificationTrigger] = []
        switch note.alarm.repeatRule {
        case .never:
            guard note.alarm.date > Date() else { return [] }
            let c = cal.dateComponents([.year, .month, .day, .hour, .minute], from: note.alarm.date)
            triggers = [UNCalendarNotificationTrigger(dateMatching: c, repeats: false)]
        case .daily:
            triggers = [UNCalendarNotificationTrigger(dateMatching: hm, repeats: true)]
        case .weekdays:
            triggers = (2...6).map { day in
                var c = hm; c.weekday = day
                return UNCalendarNotificationTrigger(dateMatching: c, repeats: true)
            }
        case .weekly:
            var c = hm; c.weekday = cal.component(.weekday, from: note.alarm.date)
            triggers = [UNCalendarNotificationTrigger(dateMatching: c, repeats: true)]
        }
        return triggers.enumerated().map { i, t in
            UNNotificationRequest(identifier: "\(prefix)\(note.id.uuidString).\(i)", content: content, trigger: t)
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                            withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound, .list])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                            withCompletionHandler completionHandler: @escaping () -> Void) {
        let idString = response.notification.request.content.userInfo["noteID"] as? String
        let action = response.actionIdentifier
        Task { @MainActor in
            guard let idString, let id = UUID(uuidString: idString) else { return }
            switch action {
            case Self.snoozeAction: AlarmScheduler.shared.snooze(id)
            case Self.doneAction: NoteStore.shared.markDone(id)
            case UNNotificationDefaultActionIdentifier:
                // The note can be gone by now (deleted after the alarm rang): show what a Dock click shows.
                if NoteStore.shared.note(id) != nil { NoteWindowManager.shared.open(id) }
                else if !NoteWindowManager.shared.bringOpenNotesToFront() { AppActions.openDashboard() }
            default: break
            }
        }
        completionHandler()
    }
}
