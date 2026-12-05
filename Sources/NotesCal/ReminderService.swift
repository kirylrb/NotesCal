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
        reminder.dueDateComponents = Self.shift(reminder.dueDateComponents, byDays: days)
        reminder.startDateComponents = Self.shift(reminder.startDateComponents, byDays: days)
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

    private static func shift(_ comps: DateComponents?, byDays days: Int) -> DateComponents? {
        guard let comps else { return nil }
        let cal = Calendar.current
        guard let date = cal.date(from: comps),
              let moved = cal.date(byAdding: .day, value: days, to: date) else { return comps }
        // Keep the original granularity: date-only reminders stay date-only.
        let units: Set<Calendar.Component> = comps.hour == nil
            ? [.year, .month, .day]
            : [.year, .month, .day, .hour, .minute]
        var result = cal.dateComponents(units, from: moved)
        result.timeZone = comps.timeZone
        return result
    }
}
