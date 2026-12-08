import EventKit
import SwiftUI

enum CalendarEditError: LocalizedError {
    case notFound
    case noCalendar
    case readOnly
    case reminderNotFound
    case noReminderList

    var errorDescription: String? {
        switch self {
        case .notFound:
            return "Could not find that calendar event."
        case .noCalendar:
            return "No calendar is available to create events."
        case .reminderNotFound:
            return "Could not find that reminder."
        case .noReminderList:
            return "No reminder list is available to create reminders."
        case .readOnly:
            return "That calendar or list is read-only, so it can't be changed."
        }
    }
}

/// Reads and updates calendar events through EventKit (the supported Apple API).
final class CalendarService {
    let store = EKEventStore()

    func requestAccess() async -> Bool {
        do {
            return try await store.requestFullAccessToEvents()
        } catch {
            return false
        }
    }

    /// Calendars available to toggle in the sidebar (de-duplicated by title).
    func sources() -> [SourceInfo] {
        var seen = Set<String>()
        var result: [SourceInfo] = []
        for cal in store.calendars(for: .event) {
            let key = "cal:" + cal.title
            if seen.insert(key).inserted {
                result.append(SourceInfo(key: key, name: cal.title, color: Color(cgColor: cal.cgColor)))
            }
        }
        return result.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    /// Writable calendars for the create-event picker.
    func writableCalendars() -> [(title: String, identifier: String)] {
        store.calendars(for: .event)
            .filter(\.allowsContentModifications)
            .map { (title: $0.title, identifier: $0.calendarIdentifier) }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    func defaultCalendarIdentifier() -> String? {
        store.defaultCalendarForNewEvents?.calendarIdentifier
            ?? writableCalendars().first?.identifier
    }

    func events(from start: Date, to end: Date) -> [TimelineItem] {
        let predicate = store.predicateForEvents(withStart: start, end: end, calendars: nil)
        return store.events(matching: predicate).map { ev in
            let base = ev.eventIdentifier ?? ev.calendarItemIdentifier
            return TimelineItem(
                // Recurring events share an eventIdentifier, so add the start time.
                id: "event:\(base)@\(ev.startDate.timeIntervalSince1970)",
                kind: .event,
                sourceID: base,
                title: ev.title ?? "(No title)",
                date: ev.startDate,
                endDate: ev.endDate,
                isAllDay: ev.isAllDay,
                isRecurring: ev.hasRecurrenceRules,
                container: ev.calendar.title,
                color: Color(cgColor: ev.calendar.cgColor),
                location: ev.location,
                detailText: ev.notes,
                url: ev.url
            )
        }
    }

    /// Creates a new event and returns its TimelineItem id fields.
    @discardableResult
    func createEvent(
        title: String,
        location: String?,
        notes: String?,
        start: Date,
        end: Date,
        isAllDay: Bool,
        calendarIdentifier: String?
    ) throws -> TimelineItem {
        let calendar: EKCalendar
        if let id = calendarIdentifier,
           let match = store.calendar(withIdentifier: id),
           match.allowsContentModifications {
            calendar = match
        } else if let def = store.defaultCalendarForNewEvents {
            calendar = def
        } else if let first = store.calendars(for: .event).first(where: \.allowsContentModifications) {
            calendar = first
        } else {
            throw CalendarEditError.noCalendar
        }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = title
        event.location = location
        event.notes = notes
        event.startDate = start
        event.endDate = end
        event.isAllDay = isAllDay
        try store.save(event, span: .thisEvent, commit: true)

        let base = event.eventIdentifier ?? event.calendarItemIdentifier
        return TimelineItem(
            id: "event:\(base)@\(event.startDate.timeIntervalSince1970)",
            kind: .event,
            sourceID: base,
            title: event.title ?? "(No title)",
            date: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            container: calendar.title,
            color: Color(cgColor: calendar.cgColor),
            location: event.location,
            detailText: event.notes,
            url: event.url
        )
    }

    /// Identifier of the writable calendar with this exact title, creating it
    /// (On My Mac when available) when there is none.
    func calendarIdentifier(named title: String, color: CGColor) throws -> String {
        if let existing = store.calendars(for: .event)
            .first(where: { $0.title == title && $0.allowsContentModifications }) {
            return existing.calendarIdentifier
        }
        // Prefer "On My Mac"; Macs with iCloud Calendar often have no local
        // source, so fall back to the default calendar's account.
        guard let source = store.sources.first(where: { $0.sourceType == .local })
            ?? store.defaultCalendarForNewEvents?.source else {
            throw CalendarEditError.noCalendar
        }
        let calendar = EKCalendar(for: .event, eventStore: store)
        calendar.title = title
        calendar.cgColor = color
        calendar.source = source
        try store.saveCalendar(calendar, commit: true)
        return calendar.calendarIdentifier
    }

    /// Moves an event to another calendar. Returns false when the event no longer exists.
    func moveEvent(identifier: String, toCalendar calendarID: String) throws -> Bool {
        guard let event = store.event(withIdentifier: identifier) else { return false }
        guard let calendar = store.calendar(withIdentifier: calendarID) else {
            throw CalendarEditError.noCalendar
        }
        if event.calendar.calendarIdentifier != calendarID {
            event.calendar = calendar
            try store.save(event, span: .thisEvent, commit: true)
        }
        return true
    }

    /// Shifts one occurrence by whole days, keeping its time of day and duration.
    /// Returns the new start date.
    func moveEvent(sourceID: String, occurrenceStart: Date, byDays days: Int) throws -> Date {
        guard let event = findEvent(sourceID: sourceID, occurrenceStart: occurrenceStart) else {
            throw CalendarEditError.notFound
        }
        guard event.calendar.allowsContentModifications else {
            throw CalendarEditError.readOnly
        }
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: days, to: event.startDate)!
        let end = cal.date(byAdding: .day, value: days, to: event.endDate)!
        event.startDate = start
        event.endDate = end
        try store.save(event, span: .thisEvent, commit: true)
        return start
    }

    /// Deletes one occurrence of an event.
    func deleteEvent(sourceID: String, occurrenceStart: Date) throws {
        guard let event = findEvent(sourceID: sourceID, occurrenceStart: occurrenceStart) else {
            throw CalendarEditError.notFound
        }
        try store.remove(event, span: .thisEvent, commit: true)
    }

    private func findEvent(sourceID: String, occurrenceStart: Date) -> EKEvent? {
        if let ev = store.event(withIdentifier: sourceID),
           abs(ev.startDate.timeIntervalSince(occurrenceStart)) < 1 {
            return ev
        }
        let cal = Calendar.current
        let from = cal.date(byAdding: .day, value: -1, to: occurrenceStart)!
        let to = cal.date(byAdding: .day, value: 1, to: occurrenceStart)!
        let pred = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        return store.events(matching: pred).first {
            ($0.eventIdentifier ?? $0.calendarItemIdentifier) == sourceID
                && abs($0.startDate.timeIntervalSince(occurrenceStart)) < 1
        }
    }
}

// MARK: - Converting to and from other kinds

extension CalendarService {
    /// Content of one occurrence of an event. A repeating event's series isn't
    /// carried over: only this occurrence is converted.
    func content(ofEvent sourceID: String, occurrenceStart: Date) throws -> ConvertedContent {
        guard let ev = findEvent(sourceID: sourceID, occurrenceStart: occurrenceStart) else {
            throw CalendarEditError.notFound
        }
        return ConvertedContent(
            title: ev.title ?? "",
            notes: ev.notes,
            start: ev.startDate,
            end: ev.endDate,
            isAllDay: ev.isAllDay,
            location: ev.location,
            url: ev.url,
            alarms: (ev.alarms ?? []).compactMap { $0.copy() as? EKAlarm },
            containerName: ev.calendar.title,
            sourceKind: .event
        )
    }

    /// Deletes an event by identifier (one that isn't on the timeline, such as
    /// the event a note was turned into). Does nothing when it's already gone.
    func deleteEvent(identifier: String) throws {
        guard let event = store.event(withIdentifier: identifier) else { return }
        try store.remove(event, span: .thisEvent, commit: true)
    }

    /// Creates an event from converted content in the writable calendar named
    /// like its source (else the default calendar). Returns the event's TimelineItem id.
    func createEvent(from c: ConvertedContent) throws -> String {
        let calendar = store.calendars(for: .event)
            .first { $0.title == c.containerName && $0.allowsContentModifications }
            ?? store.defaultCalendarForNewEvents
            ?? store.calendars(for: .event).first(where: \.allowsContentModifications)
        guard let calendar else { throw CalendarEditError.noCalendar }

        let event = EKEvent(eventStore: store)
        event.calendar = calendar
        event.title = c.title
        event.notes = c.notes
        event.location = c.location
        event.url = c.url
        event.isAllDay = c.isAllDay
        event.startDate = c.start
        event.endDate = ItemConversion.eventEnd(start: c.start, end: c.end, isAllDay: c.isAllDay)
        event.alarms = c.alarms.isEmpty ? nil : c.alarms
        event.recurrenceRules = c.recurrenceRules.isEmpty ? nil : c.recurrenceRules
        try store.save(event, span: .futureEvents, commit: true)
        let base = event.eventIdentifier ?? event.calendarItemIdentifier
        return "event:\(base)@\(event.startDate.timeIntervalSince1970)"
    }
}
