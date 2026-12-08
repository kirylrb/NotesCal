import EventKit
import SwiftUI

/// Reminders through EventKit. Shares CalendarService's EKEventStore, so one
/// store serves both calendars and reminders.
extension CalendarService {
    func requestReminderAccess() async -> Bool {
        do {
            return try await store.requestFullAccessToReminders()
        } catch {
            return false
        }
    }

    /// Reminder lists for the sidebar (de-duplicated by title).
    func reminderSources() -> [SourceInfo] {
        var seen = Set<String>()
        return store.calendars(for: .reminder)
            .compactMap { list -> SourceInfo? in
                let key = "rem:" + list.title
                guard seen.insert(key).inserted else { return nil }
                return SourceInfo(key: key, name: list.title, color: Color(cgColor: list.cgColor))
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Reminders (done or not) whose due date falls in the window.
    /// Reminders without a due date have no place on the timeline and are skipped.
    func reminders(from start: Date, to end: Date) async -> [TimelineItem] {
        let predicate = store.predicateForReminders(in: nil)
        let all: [TimelineItem] = await withCheckedContinuation { cont in
            store.fetchReminders(matching: predicate) { reminders in
                cont.resume(returning: (reminders ?? []).compactMap(Self.item(for:)))
            }
        }
        return all.filter { $0.date >= start && $0.date < end }
    }

    func setReminderCompleted(id: String, completed: Bool) throws {
        let reminder = try findReminder(id)
        reminder.isCompleted = completed
        try store.save(reminder, commit: true)
    }

    /// Shifts the due (and start) date by whole days, keeping the time, if any.
    func moveReminder(id: String, byDays days: Int) throws {
        let reminder = try findReminder(id)
        reminder.dueDateComponents = TimelineLogic.shift(reminder.dueDateComponents, byDays: days, calendar: .current)
        reminder.startDateComponents = TimelineLogic.shift(reminder.startDateComponents, byDays: days, calendar: .current)
        try store.save(reminder, commit: true)
    }

    func deleteReminder(id: String) throws {
        try store.remove(try findReminder(id), commit: true)
    }

    private func findReminder(_ id: String) throws -> EKReminder {
        guard let reminder = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw CalendarEditError.reminderNotFound
        }
        guard reminder.calendar.allowsContentModifications else {
            throw CalendarEditError.readOnly
        }
        return reminder
    }

    private static func item(for reminder: EKReminder) -> TimelineItem? {
        guard let comps = reminder.dueDateComponents,
              let due = Calendar.current.date(from: comps) else { return nil }
        var item = TimelineItem(
            id: "reminder:\(reminder.calendarItemIdentifier)",
            kind: .reminder,
            sourceID: reminder.calendarItemIdentifier,
            title: reminder.title ?? "(No title)",
            date: due,
            isAllDay: comps.hour == nil,
            container: reminder.calendar.title,
            color: Color(cgColor: reminder.calendar.cgColor),
            detailText: reminder.notes,
            url: reminder.url
        )
        item.isCompleted = reminder.isCompleted
        return item
    }
}

// MARK: - Converting to and from other kinds

extension CalendarService {
    /// Content of a reminder (read-only lists can be converted from, too).
    func content(ofReminder id: String) throws -> ConvertedContent {
        guard let r = store.calendarItem(withIdentifier: id) as? EKReminder else {
            throw CalendarEditError.reminderNotFound
        }
        let comps = r.dueDateComponents
        let due = comps.flatMap { Calendar.current.date(from: $0) }
            ?? r.startDateComponents.flatMap { Calendar.current.date(from: $0) }
            ?? Calendar.current.startOfDay(for: Date())
        var c = ConvertedContent(
            title: r.title ?? "",
            notes: r.notes,
            start: due,
            isAllDay: comps?.hour == nil,
            location: r.location,
            url: r.url,
            containerName: r.calendar.title,
            sourceKind: .reminder
        )
        c.isCompleted = r.isCompleted
        c.reminderPriority = r.priority
        c.alarms = (r.alarms ?? []).compactMap { $0.copy() as? EKAlarm }
        c.recurrenceRules = (r.recurrenceRules ?? []).compactMap { $0.copy() as? EKRecurrenceRule }
        return c
    }

    /// Creates a reminder from converted content in the writable list named
    /// like its source (else the default list). Returns the reminder's TimelineItem id.
    func createReminder(from c: ConvertedContent) throws -> String {
        let list = store.calendars(for: .reminder)
            .first { $0.title == c.containerName && $0.allowsContentModifications }
            ?? store.defaultCalendarForNewReminders()
            ?? store.calendars(for: .reminder).first(where: \.allowsContentModifications)
        guard let list else { throw CalendarEditError.noReminderList }

        let reminder = EKReminder(eventStore: store)
        reminder.calendar = list
        reminder.title = c.title
        reminder.notes = c.notes
        reminder.location = c.location
        reminder.url = c.url
        reminder.priority = c.reminderPriority
        reminder.dueDateComponents = ItemConversion.dueComponents(
            for: c.start, isAllDay: c.isAllDay, calendar: .current
        )
        reminder.alarms = c.alarms.isEmpty ? nil : c.alarms
        reminder.recurrenceRules = c.recurrenceRules.isEmpty ? nil : c.recurrenceRules
        reminder.isCompleted = c.isCompleted
        try store.save(reminder, commit: true)
        return "reminder:\(reminder.calendarItemIdentifier)"
    }
}
