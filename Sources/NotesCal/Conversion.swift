import EventKit
import Foundation

/// What carries over when an event, reminder or note becomes another kind.
struct ConvertedContent {
    var title: String
    /// Free text: the event's or reminder's notes, or the note's body.
    var notes: String?
    var start: Date
    /// Events only (reminders have just a due date).
    var end: Date?
    var isAllDay: Bool
    var location: String?
    var url: URL?
    var isCompleted = false
    /// EventKit reminder priority: 0 none, 1–4 high, 5 medium, 6–9 low.
    var reminderPriority = 0
    var alarms: [EKAlarm] = []
    var recurrenceRules: [EKRecurrenceRule] = []
    /// Calendar, list or folder it came from: the new item goes to the
    /// calendar or list with the same name when there is one.
    var containerName: String
    var sourceKind: ItemKind
}

/// Time and options of an event or reminder that became a note. Notes can't
/// hold them, so NotesCal keeps them locally and uses them when the note is
/// converted back.
struct NoteSchedule: Codable, Equatable {
    var start: Date
    var end: Date?
    var isAllDay: Bool
    var location: String?
    var url: URL?
    /// Relative alarm offsets in seconds (absolute alarms are kept as dates).
    var alarmOffsets: [Double] = []
    var alarmDates: [Date] = []
    var reminderPriority = 0
    /// The lines NotesCal wrote above the original text, removed again on the way back.
    var header: [String]
}

enum ItemConversion {
    // MARK: Priority

    static func reminderPriority(for p: NotePriority) -> Int {
        switch p {
        case .doFirst: return 1          // high
        case .schedule: return 0         // the default: no priority
        case .delegate: return 5         // medium
        case .avoid: return 9            // low
        }
    }

    static func notePriority(forReminderPriority raw: Int) -> NotePriority {
        switch raw {
        case 1...4: return .doFirst
        case 5: return .delegate
        case 6...9: return .avoid
        default: return .schedule
        }
    }

    // MARK: Dates

    /// Reminder due date components: date only for all-day, otherwise down to the minute.
    static func dueComponents(for date: Date, isAllDay: Bool, calendar: Calendar) -> DateComponents {
        let units: Set<Calendar.Component> = isAllDay
            ? [.year, .month, .day]
            : [.year, .month, .day, .hour, .minute]
        var comps = calendar.dateComponents(units, from: date)
        comps.calendar = calendar
        if !isAllDay { comps.timeZone = calendar.timeZone }
        return comps
    }

    /// End for a new event: kept when known and valid, the same day for all-day
    /// events, otherwise one hour after the start.
    static func eventEnd(start: Date, end: Date?, isAllDay: Bool) -> Date {
        if let end, end >= start { return end }
        return isAllDay ? start : start.addingTimeInterval(3600)
    }

    // MARK: Note text

    /// Lines written above the original text when an event or reminder becomes a note.
    static func noteHeader(for c: ConvertedContent, calendar: Calendar = .current) -> [String] {
        var lines: [String] = []
        let label = c.sourceKind == .reminder ? "Due" : "When"
        lines.append("\(label): " + whenText(c, calendar: calendar))
        if let loc = c.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
            lines.append("Where: \(loc)")
        }
        lines.append((c.sourceKind == .reminder ? "List: " : "Calendar: ") + c.containerName)
        if let url = c.url { lines.append("Link: \(url.absoluteString)") }
        return lines
    }

    static func whenText(_ c: ConvertedContent, calendar: Calendar = .current) -> String {
        var dateStyle = Date.FormatStyle(date: .abbreviated, time: .omitted)
        dateStyle.timeZone = calendar.timeZone
        var dateTimeStyle = Date.FormatStyle(date: .abbreviated, time: .shortened)
        dateTimeStyle.timeZone = calendar.timeZone
        var timeStyle = Date.FormatStyle(date: .omitted, time: .shortened)
        timeStyle.timeZone = calendar.timeZone

        if c.isAllDay {
            var s = c.start.formatted(dateStyle)
            // EventKit all-day ends are the last day (or the next midnight).
            if let end = c.end, let last = calendar.date(byAdding: .second, value: -1, to: end),
               last > c.start, !calendar.isDate(last, inSameDayAs: c.start) {
                s += " – " + last.formatted(dateStyle)
            }
            return s + " (all day)"
        }
        var s = c.start.formatted(dateTimeStyle)
        if let end = c.end, end > c.start {
            s += " – " + (calendar.isDate(end, inSameDayAs: c.start)
                ? end.formatted(timeStyle) : end.formatted(dateTimeStyle))
        }
        return s
    }

    /// Note text for a converted event or reminder: header, blank line, original notes.
    static func noteLines(header: [String], notes: String?) -> [String] {
        let text = notes?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return text.isEmpty ? header : header + [""] + text.components(separatedBy: .newlines)
    }

    /// The note's body without the header NotesCal wrote (if it's still there
    /// unchanged), so converting back doesn't stack headers.
    static func strippingHeader(_ header: [String], from body: String) -> String {
        var lines = body.components(separatedBy: .newlines)
        var i = 0
        func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }
        while !lines.isEmpty, trimmed(lines[0]).isEmpty { lines.removeFirst() }
        for h in header {
            guard i < lines.count, trimmed(lines[i]) == trimmed(h) else { return body }
            i += 1
        }
        return lines.dropFirst(i).joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Body of a note made with "New note for this event", without the
    /// When/Where/Calendar lines it started with.
    static func strippingEventNoteHeader(_ body: String) -> String {
        var lines = body.components(separatedBy: .newlines)
        let prefixes = ["When: ", "Where: ", "Calendar: "]
        while let first = lines.first {
            let t = first.trimmingCharacters(in: .whitespaces)
            guard t.isEmpty || prefixes.contains(where: t.hasPrefix) else { break }
            lines.removeFirst()
        }
        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// `extra` added below `text` after a blank line (either may be empty).
    static func appending(_ extra: String, to text: String?) -> String? {
        let a = text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let b = extra.trimmingCharacters(in: .whitespacesAndNewlines)
        if b.isEmpty || a.contains(b) { return a.isEmpty ? nil : a }
        return a.isEmpty ? b : a + "\n\n" + b
    }

    /// The schedule's times moved by whole days when the note was moved in
    /// NotesCal after the conversion (keeps time of day and duration).
    static func shifted(_ s: NoteSchedule, toDay day: Date, calendar: Calendar) -> NoteSchedule {
        let days = TimelineLogic.dayOffset(from: s.start, to: day, calendar: calendar)
        guard days != 0 else { return s }
        var copy = s
        copy.start = calendar.date(byAdding: .day, value: days, to: s.start)!
        copy.end = s.end.flatMap { calendar.date(byAdding: .day, value: days, to: $0) }
        copy.alarmDates = s.alarmDates.compactMap { calendar.date(byAdding: .day, value: days, to: $0) }
        return copy
    }
}

extension ItemKind {
    var displayName: String {
        switch self {
        case .event: return "Event"
        case .note: return "Note"
        case .reminder: return "Reminder"
        }
    }

    var symbol: String {
        switch self {
        case .event: return "calendar"
        case .note: return "note.text"
        case .reminder: return "checklist"
        }
    }
}
