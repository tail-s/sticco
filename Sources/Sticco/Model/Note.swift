import Foundation

enum NoteColor: String, Codable, CaseIterable, Identifiable {
    case yellow, peach, mint, sky, lilac, graphite
    var id: String { rawValue }
}

enum RepeatRule: String, Codable, CaseIterable, Identifiable {
    case never, daily, weekdays, weekly
    var id: String { rawValue }
}

struct Alarm: Codable, Equatable {
    var isOn: Bool = false
    /// For `.never` the full date matters; for repeating rules only the time (and weekday for `.weekly`).
    var date: Date = Alarm.nextFullHour()
    var repeatRule: RepeatRule = .never

    static func nextFullHour() -> Date {
        let cal = Calendar.current
        // A minute of margin, so an alarm armed at 14:59:30 is not due seconds later.
        let now = Date().addingTimeInterval(60)
        let start = cal.dateInterval(of: .hour, for: now)?.start ?? now
        return cal.date(byAdding: .hour, value: 1, to: start) ?? now.addingTimeInterval(3600)
    }

    /// A one-off alarm whose time has passed can never fire.
    var isExpired: Bool { repeatRule == .never && date <= Date() }
    /// The date to show or arm: a passed one-off date is replaced by the next full hour.
    var freshDate: Date { isExpired ? Alarm.nextFullHour() : date }
    /// Switching an alarm on never arms a time that has already passed.
    mutating func setOn(_ on: Bool) {
        if on { date = freshDate }
        isOn = on
    }
    /// Turning an armed repeating alarm into a one-off keeps its time (and weekday) but never leaves it on a day that has passed.
    mutating func setRepeat(_ rule: RepeatRule) {
        let old = repeatRule
        repeatRule = rule
        guard isOn, isExpired else { return }
        let cal = Calendar.current
        var next = cal.dateComponents([.hour, .minute], from: date)
        if old == .weekly { next.weekday = cal.component(.weekday, from: date) }
        date = cal.nextDate(after: Date(), matching: next, matchingPolicy: .nextTime) ?? Alarm.nextFullHour()
    }
}

/// A progress stage such as "Not started". Built-in stages are localized by id; renamed or custom ones carry `customName`.
struct Stage: Codable, Identifiable, Equatable {
    enum Tone: String, Codable { case todo, doing, done, custom }
    var id: String
    var customName: String?
    var tone: Tone

    static let defaults: [Stage] = [
        Stage(id: "todo", customName: nil, tone: .todo),
        Stage(id: "doing", customName: nil, tone: .doing),
        Stage(id: "done", customName: nil, tone: .done),
    ]
}

struct CodableRect: Codable, Equatable {
    var x: Double, y: Double, width: Double, height: Double
    init(_ r: CGRect) { x = r.origin.x; y = r.origin.y; width = r.size.width; height = r.size.height }
    var rect: CGRect { CGRect(x: x, y: y, width: width, height: height) }
}

struct Note: Codable, Identifiable, Equatable {
    var id = UUID()
    var title = ""
    var body = ""
    var stageID = "todo"
    var color: NoteColor = .yellow
    var alarm = Alarm()
    var isOpen = true
    var keepOnTop = false
    var frame: CodableRect?
    var createdAt = Date()
    var updatedAt = Date()
    /// Set while the note sits in Recently Deleted.
    var deletedAt: Date?
    /// The sticky shows only its title bar and subtitle. `frame` keeps the expanded size.
    var isCollapsed = false
    /// The sticky window's opacity, from 1 (opaque) down to `Note.opacities.last`.
    var opacity: Double = 1

    /// The steps offered for a sticky's opacity.
    static let opacities: [Double] = [1, 0.9, 0.75, 0.6]

    var lines: [NoteLine] { NoteLine.parse(body) }

    var checklist: (done: Int, total: Int) {
        lines.reduce(into: (0, 0)) { acc, line in
            if case .check(let done) = line.kind { acc.1 += 1; if done { acc.0 += 1 } }
        }
    }
}

/// One line of a note body. Syntax: "[ ]" / "[]" / "[x]" checkbox, "- " (or "• ", "* ") bullet, anything else plain text.
struct NoteLine: Identifiable, Equatable {
    enum Kind: Equatable { case check(Bool), bullet, text }
    let id: Int
    var kind: Kind
    var text: String

    static func parse(_ body: String) -> [NoteLine] {
        body.components(separatedBy: "\n").enumerated().map { i, raw in
            let trimmed = raw.drop(while: { $0 == " " || $0 == "\t" })
            if trimmed.hasPrefix("[") , let close = trimmed.firstIndex(of: "]") {
                let inside = trimmed[trimmed.index(after: trimmed.startIndex)..<close]
                if inside.isEmpty || inside == " " || inside == "x" || inside == "X" {
                    let rest = trimmed[trimmed.index(after: close)...].drop(while: { $0 == " " })
                    return NoteLine(id: i, kind: .check(inside == "x" || inside == "X"), text: String(rest))
                }
            }
            for marker in ["- ", "• ", "* "] where trimmed.hasPrefix(marker) {
                return NoteLine(id: i, kind: .bullet, text: String(trimmed.dropFirst(marker.count)))
            }
            return NoteLine(id: i, kind: .text, text: raw)
        }
    }

    /// Flips the checkbox on line `index`, normalizing "[]" to "[ ]".
    static func toggleCheck(at index: Int, in body: String) -> String {
        var rows = body.components(separatedBy: "\n")
        guard rows.indices.contains(index) else { return body }
        let lines = parse(body)
        guard case .check(let done) = lines[index].kind else { return body }
        let indent = rows[index].prefix(while: { $0 == " " || $0 == "\t" })
        rows[index] = indent + (done ? "[ ] " : "[x] ") + lines[index].text
        return rows.joined(separator: "\n")
    }
}

// MARK: - Tolerant decoding
// Missing or unreadable fields fall back to defaults, so files written by older or newer versions still load
// instead of failing as a whole.

extension KeyedDecodingContainer {
    func value<T: Decodable>(_ key: Key, _ fallback: @autoclosure () -> T) -> T {
        (try? decodeIfPresent(T.self, forKey: key)) ?? fallback()
    }
}

/// Decodes an element, or nil when it is unreadable, so one bad note doesn't sink the whole file.
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

extension Note {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Note()
        id = c.value(.id, d.id)
        title = c.value(.title, d.title)
        body = c.value(.body, d.body)
        stageID = c.value(.stageID, d.stageID)
        color = c.value(.color, d.color)
        alarm = c.value(.alarm, d.alarm)
        isOpen = c.value(.isOpen, d.isOpen)
        keepOnTop = c.value(.keepOnTop, d.keepOnTop)
        frame = c.value(.frame, d.frame)
        createdAt = c.value(.createdAt, d.createdAt)
        updatedAt = c.value(.updatedAt, d.updatedAt)
        deletedAt = c.value(.deletedAt, nil)
        isCollapsed = c.value(.isCollapsed, d.isCollapsed)
        opacity = min(max(c.value(.opacity, d.opacity), Note.opacities.last ?? 0.6), 1)
    }
}

extension Alarm {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let d = Alarm()
        isOn = c.value(.isOn, d.isOn)
        date = c.value(.date, d.date)
        repeatRule = c.value(.repeatRule, d.repeatRule)
    }
}

extension Stage {
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = c.value(.id, "stage-\(UUID().uuidString.prefix(8))")
        customName = c.value(.customName, nil)
        tone = c.value(.tone, Tone.custom)
    }
}
