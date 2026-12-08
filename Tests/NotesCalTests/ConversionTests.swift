import Foundation
import Testing
@testable import NotesCal

private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
}()

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

private func content(_ kind: ItemKind, start: Date, end: Date? = nil, allDay: Bool = false) -> ConvertedContent {
    ConvertedContent(
        title: "Dentist", notes: "Bring card", start: start, end: end, isAllDay: allDay,
        location: "Main St 1", url: URL(string: "https://example.com"),
        containerName: "Personal", sourceKind: kind
    )
}

@Suite("Item conversion")
struct ConversionTests {
    @Test func priorityRoundTrips() {
        for p in NotePriority.allCases {
            #expect(ItemConversion.notePriority(forReminderPriority: ItemConversion.reminderPriority(for: p)) == p)
        }
        #expect(ItemConversion.notePriority(forReminderPriority: 3) == .doFirst)
        #expect(ItemConversion.notePriority(forReminderPriority: 0) == .schedule)
    }

    @Test func newEventsStartAtTheNextHalfHour() {
        #expect(ItemConversion.nextHalfHour(after: date(2026, 12, 8, 14, 0), calendar: cal) == date(2026, 12, 8, 14, 30))
        #expect(ItemConversion.nextHalfHour(after: date(2026, 12, 8, 14, 10), calendar: cal) == date(2026, 12, 8, 14, 30))
        #expect(ItemConversion.nextHalfHour(after: date(2026, 12, 8, 14, 30), calendar: cal) == date(2026, 12, 8, 15, 0))
        #expect(ItemConversion.nextHalfHour(after: date(2026, 12, 8, 23, 45), calendar: cal) == date(2026, 12, 9, 0, 0))
    }

    @Test func dueComponentsKeepTimeOnlyWhenTimed() {
        let d = date(2026, 12, 8, 14, 30)
        let timed = ItemConversion.dueComponents(for: d, isAllDay: false, calendar: cal)
        #expect(timed.hour == 14 && timed.minute == 30 && timed.day == 8)
        #expect(cal.date(from: timed) == d)
        let allDay = ItemConversion.dueComponents(for: d, isAllDay: true, calendar: cal)
        #expect(allDay.hour == nil && allDay.day == 8)
    }

    @Test func eventEndDefaults() {
        let s = date(2026, 12, 8, 9)
        #expect(ItemConversion.eventEnd(start: s, end: nil, isAllDay: false) == date(2026, 12, 8, 10))
        #expect(ItemConversion.eventEnd(start: s, end: nil, isAllDay: true) == s)
        #expect(ItemConversion.eventEnd(start: s, end: date(2026, 12, 8, 11), isAllDay: false) == date(2026, 12, 8, 11))
    }

    @Test func headerListsDetails() {
        let h = ItemConversion.noteHeader(for: content(.event, start: date(2026, 12, 8, 9), end: date(2026, 12, 8, 10)), calendar: cal)
        #expect(h.count == 4)
        #expect(h[0].hasPrefix("When: "))
        #expect(h[1] == "Where: Main St 1")
        #expect(h[2] == "Calendar: Personal")
        #expect(h[3] == "Link: https://example.com")
        let r = ItemConversion.noteHeader(for: content(.reminder, start: date(2026, 12, 8), allDay: true), calendar: cal)
        #expect(r[0].hasPrefix("Due: ") && r[0].hasSuffix("(all day)"))
        #expect(r[2] == "List: Personal")
    }

    @Test func headerStripsBackOff() {
        let header = ["When: Dec 8", "Calendar: Personal"]
        let lines = ItemConversion.noteLines(header: header, notes: "Bring card\nAnd ID")
        let body = lines.joined(separator: "\n")
        #expect(ItemConversion.strippingHeader(header, from: body) == "Bring card\nAnd ID")
        #expect(ItemConversion.strippingHeader(header, from: "\n" + header.joined(separator: "\n")) == "")
        // Edited header: body is kept as is.
        let edited = "When: Dec 9\nCalendar: Personal\n\nBring card"
        #expect(ItemConversion.strippingHeader(header, from: edited) == edited)
    }

    @Test func scheduleFollowsMovedNote() {
        let s = NoteSchedule(
            start: date(2026, 12, 8, 9), end: date(2026, 12, 8, 10), isAllDay: false,
            alarmDates: [date(2026, 12, 8, 8)], header: []
        )
        let moved = ItemConversion.shifted(s, toDay: date(2026, 12, 10, 17), calendar: cal)
        #expect(moved.start == date(2026, 12, 10, 9))
        #expect(moved.end == date(2026, 12, 10, 10))
        #expect(moved.alarmDates == [date(2026, 12, 10, 8)])
        #expect(ItemConversion.shifted(s, toDay: date(2026, 12, 8, 20), calendar: cal) == s)
    }

    @Test func eventNoteHeaderIsDropped() {
        let body = "When: 7 Dec 2026 at 21:45\nWhere: Office\nCalendar: Work\n\nAsk about budget"
        #expect(ItemConversion.strippingEventNoteHeader(body) == "Ask about budget")
        #expect(ItemConversion.strippingEventNoteHeader("When: x\nCalendar: Work") == "")
        #expect(ItemConversion.strippingEventNoteHeader("Plain text") == "Plain text")
    }

    @Test func appendingFoldsTextOnce() {
        #expect(ItemConversion.appending("B", to: "A") == "A\n\nB")
        #expect(ItemConversion.appending("B", to: nil) == "B")
        #expect(ItemConversion.appending("", to: "A") == "A")
        #expect(ItemConversion.appending("", to: " ") == nil)
        #expect(ItemConversion.appending("A", to: "A and more") == "A and more")
    }
}
