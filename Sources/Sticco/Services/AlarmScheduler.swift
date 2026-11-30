import AppKit
import Combine
import UserNotifications

/// Mirrors every note's alarm into UNUserNotificationCenter. Requests are rebuilt from the store on each change.
@MainActor
final class AlarmScheduler: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = AlarmScheduler()
    private var bag = Set<AnyCancellable>()
    private let prefix = "sticco.alarm."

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
        let prefix = self.prefix
        let requests = notes.filter { $0.alarm.isOn }.flatMap(makeRequests)
        center.getPendingNotificationRequests { pending in
            let stale = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            center.removePendingNotificationRequests(withIdentifiers: stale)
            for r in requests { center.add(r) }
        }
    }

    private func makeRequests(_ note: Note) -> [UNNotificationRequest] {
        let s = AppSettings.shared.strings
        let content = UNMutableNotificationContent()
        content.title = note.title.isEmpty ? s.untitled : note.title
        content.body = note.lines.map(\.text).filter { !$0.isEmpty }.prefix(3).joined(separator: "\n")
        content.sound = AppSettings.shared.alarmSound ? .default : nil
        content.userInfo = ["noteID": note.id.uuidString]
        content.threadIdentifier = note.id.uuidString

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
        Task { @MainActor in
            if let idString, let id = UUID(uuidString: idString) { NoteWindowManager.shared.open(id) }
        }
        completionHandler()
    }
}
