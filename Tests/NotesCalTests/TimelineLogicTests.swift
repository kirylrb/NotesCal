import Foundation
import Testing
@testable import NotesCal

/// Fixed calendar and dates so results don't depend on the machine running them.
/// Europe/Berlin switches to summer time on 2026-03-29.
private let cal: Calendar = {
    var c = Calendar(identifier: .gregorian)
    c.timeZone = TimeZone(identifier: "Europe/Berlin")!
    return c
}()

private func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0) -> Date {
    cal.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min))!
}

private func item(
    _ id: String, _ kind: ItemKind, _ date: Date,
    end: Date? = nil, allDay: Bool = false
) -> TimelineItem {
    TimelineItem(
        id: id, kind: kind, sourceID: id, title: id, date: date,
        endDate: end, isAllDay: allDay, container: "Test", color: .gray
    )
}

@Suite("Date window")
struct WindowTests {
    let now = date(2026, 12, 5, 15, 30)

    @Test func today() {
        let w = TimelineLogic.window(for: .today, today: now, calendar: cal)
        #expect(w.start == date(2026, 12, 5))
        #expect(w.end == date(2026, 12, 6))
    }

    @Test func plusMinusOneWeek() {
        let w = TimelineLogic.window(for: .week, today: now, calendar: cal)
        #expect(w.start == date(2026, 11, 28))
        #expect(w.end == date(2026, 12, 13))
    }

    @Test func pastThirtyDaysEndsAfterToday() {
        let w = TimelineLogic.window(for: .past30, today: now, calendar: cal)
        #expect(w.start == date(2026, 11, 5))
        #expect(w.end == date(2026, 12, 6))
    }

    @Test func thisYearIsTheCalendarYear() {
        let w = TimelineLogic.window(for: .thisYear, today: now, calendar: cal)
        #expect(w.start == date(2026, 1, 1))
        #expect(w.end == date(2027, 1, 1))
    }

    @Test func allTimeIsBounded() {
        let w = TimelineLogic.window(for: .allTime, today: now, calendar: cal)
        #expect(w.start == date(1986, 12, 5))
        #expect(w.end == date(2036, 12, 5))
    }
}

@Suite("Grouping and order")
struct SectionTests {
    let now = date(2026, 12, 5, 9)
    let window = (start: date(2026, 12, 1), end: date(2026, 12, 10))
    let noPriority: (TimelineItem) -> NotePriority = { _ in .schedule }

    @Test func groupsByDayInDateOrder() {
        let items = [
            item("late", .event, date(2026, 12, 7, 18)),
            item("early", .event, date(2026, 12, 3, 8)),
            item("same-day", .event, date(2026, 12, 7, 9)),
        ]
        let sections = TimelineLogic.daySections(
            items, window: window, today: now, includeEmptyToday: false,
            calendar: cal, priority: noPriority
        )
        #expect(sections.map(\.day) == [date(2026, 12, 3), date(2026, 12, 7)])
        #expect(sections[1].items.map(\.id) == ["same-day", "late"])
    }

    @Test func allDayComesFirstThenTime() {
        let items = [
            item("noon", .event, date(2026, 12, 3, 12)),
            item("all-day", .event, date(2026, 12, 3), allDay: true),
            item("morning", .reminder, date(2026, 12, 3, 8)),
        ]
        let sections = TimelineLogic.daySections(
            items, window: window, today: now, includeEmptyToday: false,
            calendar: cal, priority: noPriority
        )
        #expect(sections.first?.items.map(\.id) == ["all-day", "morning", "noon"])
    }

    @Test func notesSortByPriorityBeforeTime() {
        let priorities: [String: NotePriority] = ["avoid": .avoid, "first": .doFirst]
        let items = [
            item("avoid", .note, date(2026, 12, 3, 8)),
            item("first", .note, date(2026, 12, 3, 20)),
        ]
        let sections = TimelineLogic.daySections(
            items, window: window, today: now, includeEmptyToday: false,
            calendar: cal, priority: { priorities[$0.id] ?? .schedule }
        )
        #expect(sections.first?.items.map(\.id) == ["first", "avoid"])
    }

    @Test func eventsAndRemindersByTimeThenNotesByPriority() {
        let priorities: [String: NotePriority] = [
            "first-event": .doFirst, "avoid-event": .avoid,
            "first-note": .doFirst, "avoid-note": .avoid,
        ]
        let items = [
            item("first-note", .note, date(2026, 12, 3, 20)),
            item("avoid-note", .note, date(2026, 12, 3, 6)),
            item("first-event", .event, date(2026, 12, 3, 10)),
            item("reminder", .reminder, date(2026, 12, 3, 8)),
            item("avoid-event", .event, date(2026, 12, 3, 7)),
            item("all-day", .reminder, date(2026, 12, 3), allDay: true),
        ]
        let sections = TimelineLogic.daySections(
            items, window: window, today: now, includeEmptyToday: false,
            calendar: cal, priority: { priorities[$0.id] ?? .schedule }
        )
        #expect(sections.first?.items.map(\.id) == [
            "all-day", "avoid-event", "reminder", "first-event", "first-note", "avoid-note",
        ])
    }

    @Test func emptyTodayOnlyWhenAskedAndInWindow() {
        let withToday = TimelineLogic.daySections(
            [], window: window, today: now, includeEmptyToday: true,
            calendar: cal, priority: noPriority
        )
        #expect(withToday.map(\.day) == [date(2026, 12, 5)])
        #expect(withToday.first?.items.isEmpty == true)

        let searching = TimelineLogic.daySections(
            [], window: window, today: now, includeEmptyToday: false,
            calendar: cal, priority: noPriority
        )
        #expect(searching.isEmpty)

        let outside = TimelineLogic.daySections(
            [], window: (date(2027, 1, 1), date(2027, 2, 1)), today: now,
            includeEmptyToday: true, calendar: cal, priority: noPriority
        )
        #expect(outside.isEmpty)
    }
}

@Suite("Moving by days")
struct MoveTests {
    @Test func dayOffsetIgnoresTimeOfDay() {
        #expect(TimelineLogic.dayOffset(from: date(2026, 12, 5, 23, 59), to: date(2026, 12, 6, 0, 1), calendar: cal) == 1)
        #expect(TimelineLogic.dayOffset(from: date(2026, 12, 5, 8), to: date(2026, 12, 2, 20), calendar: cal) == -3)
        #expect(TimelineLogic.dayOffset(from: date(2026, 12, 5, 8), to: date(2026, 12, 5, 20), calendar: cal) == 0)
    }

    @Test func dayOffsetAcrossDaylightSavingChange() {
        #expect(TimelineLogic.dayOffset(from: date(2026, 3, 28, 10), to: date(2026, 3, 30), calendar: cal) == 2)
    }

    @Test func timedComponentsKeepTheirTimeAcrossDaylightSaving() {
        let comps = DateComponents(year: 2026, month: 3, day: 28, hour: 10, minute: 15)
        let moved = TimelineLogic.shift(comps, byDays: 1, calendar: cal)
        #expect(moved?.day == 29)
        #expect(moved?.hour == 10)
        #expect(moved?.minute == 15)
    }

    @Test func dateOnlyComponentsStayDateOnly() {
        let comps = DateComponents(year: 2026, month: 1, day: 31)
        let moved = TimelineLogic.shift(comps, byDays: 1, calendar: cal)
        #expect(moved?.month == 2)
        #expect(moved?.day == 1)
        #expect(moved?.hour == nil)
    }

    @Test func missingComponentsStayMissing() {
        #expect(TimelineLogic.shift(nil, byDays: 3, calendar: cal) == nil)
    }

    @Test func timedMoveIntoThePastIsRefused() {
        let now = date(2026, 12, 5, 12)
        let at9 = date(2026, 12, 8, 9)
        #expect(TimelineLogic.isMoveIntoPast(at9, isAllDay: false, toDay: date(2026, 12, 4), now: now, calendar: cal))
        // Today at 09:00 is already past at noon; tomorrow is fine.
        #expect(TimelineLogic.isMoveIntoPast(at9, isAllDay: false, toDay: date(2026, 12, 5), now: now, calendar: cal))
        #expect(!TimelineLogic.isMoveIntoPast(at9, isAllDay: false, toDay: date(2026, 12, 6), now: now, calendar: cal))
    }

    @Test func dateOnlyMoveToTodayIsAllowed() {
        let now = date(2026, 12, 5, 23)
        let day = date(2026, 12, 8)
        #expect(!TimelineLogic.isMoveIntoPast(day, isAllDay: true, toDay: date(2026, 12, 5), now: now, calendar: cal))
        #expect(TimelineLogic.isMoveIntoPast(day, isAllDay: true, toDay: date(2026, 12, 4), now: now, calendar: cal))
    }

    @Test func noteOverrideClearsOnItsRealEditDay() {
        let real = date(2026, 12, 1, 9)
        #expect(TimelineLogic.noteDateOverride(realEditDate: real, moved: date(2026, 12, 1, 18), calendar: cal) == nil)
        #expect(TimelineLogic.noteDateOverride(realEditDate: real, moved: date(2026, 12, 4, 9), calendar: cal) == date(2026, 12, 4, 9))
    }
}

@Suite("Done state")
struct DoneTests {
    let now = date(2026, 12, 5, 12)

    @Test func eventsEndAtTheirEndTime() {
        #expect(item("past", .event, date(2026, 12, 5, 9), end: date(2026, 12, 5, 10)).hasEnded(at: now))
        #expect(!item("running", .event, date(2026, 12, 5, 11), end: date(2026, 12, 5, 13)).hasEnded(at: now))
    }

    @Test func eventWithoutEndUsesItsStart() {
        #expect(item("started", .event, date(2026, 12, 5, 11)).hasEnded(at: now))
    }

    @Test func notesAndRemindersNeverEnd() {
        #expect(!item("note", .note, date(2026, 12, 1)).hasEnded(at: now))
        #expect(!item("reminder", .reminder, date(2026, 12, 1)).hasEnded(at: now))
    }

    @Test func clockWakesAtTheSoonestEventEnd() {
        let ends = [date(2026, 12, 5, 9), date(2026, 12, 5, 17), date(2026, 12, 5, 13)]
        #expect(TimelineLogic.nextClockChange(after: now, endDates: ends, calendar: cal) == date(2026, 12, 5, 13))
    }

    @Test func clockWakesAtMidnightWithNothingEnding() {
        let ends = [date(2026, 12, 5, 9), date(2026, 12, 7, 10)]
        #expect(TimelineLogic.nextClockChange(after: now, endDates: ends, calendar: cal) == date(2026, 12, 6))
        #expect(TimelineLogic.nextClockChange(after: now, endDates: [], calendar: cal) == date(2026, 12, 6))
    }
}

@Suite("Drag payloads")
struct DragPayloadTests {
    @Test func itemRoundTrip() {
        let note = item("note:x-coredata://ABC/ICNote/p42", .note, Date())
        #expect(TimelineLogic.itemID(fromDragPayload: TimelineLogic.dragPayload(for: note)) == note.id)
    }

    @Test func priorityRoundTrip() {
        for p in NotePriority.allCases {
            #expect(TimelineLogic.priority(fromDragPayload: TimelineLogic.dragPayload(for: p)) == p)
        }
    }

    @Test func foreignTextIsIgnored() {
        #expect(TimelineLogic.itemID(fromDragPayload: "hello") == nil)
        #expect(TimelineLogic.priority(fromDragPayload: "notescal-priority:9") == nil)
        #expect(TimelineLogic.priority(fromDragPayload: "notescal-item:event:1") == nil)
    }
}

@Suite("Note text")
struct NoteTextTests {
    @Test func blockTagsBecomeLines() {
        #expect(NotesService.stripResidualMarkup("<div>Hello</div><div>World</div>") == "Hello\nWorld")
    }

    @Test func imagesAndInlineTagsAreRemoved() {
        let html = #"<div>Before<img src="a.png" style="max-width: 100%"> <span class="x">after</span></div>"#
        #expect(NotesService.stripResidualMarkup(html) == "Before after")
    }

    @Test func entitiesAreDecoded() {
        #expect(NotesService.stripResidualMarkup("Tom &amp; Jerry&nbsp;&mdash; &quot;hi&quot;") == "Tom & Jerry — \"hi\"")
    }

    @Test func emptyLinesCollapse() {
        #expect(NotesService.stripResidualMarkup("<p>a</p><br><br><br><br><p>b</p>") == "a\n\nb")
    }
}

@Suite("Notes smart folders")
struct SmartFolderTests {
    private func row(_ id: String, in folder: String, realFolder: String? = nil) -> NoteRow {
        NoteRow(
            id: id, title: id, modified: Date(timeIntervalSince1970: 0),
            folder: folder, folderID: "f:" + folder, containerID: "f:" + (realFolder ?? folder)
        )
    }

    @Test func smartFolderNotesAreNotDuplicated() {
        let rows = [
            row("a", in: "Notes"), row("b", in: "Work"),
            row("a", in: "Smart", realFolder: "Notes"), row("b", in: "Smart", realFolder: "Work"),
        ]
        let split = TimelineLogic.splitSmartFolders(rows)
        #expect(split.notes.map(\.id) == ["a", "b"])
        #expect(split.notes.map(\.folder) == ["Notes", "Work"])
        #expect(split.smartFolders == ["Smart": ["a", "b"]])
    }

    @Test func smartFolderListedFirstStillKeepsRealFolder() {
        let rows = [row("a", in: "Smart", realFolder: "Notes"), row("a", in: "Notes")]
        let split = TimelineLogic.splitSmartFolders(rows)
        #expect(split.notes.map(\.folder) == ["Notes"])
        #expect(split.smartFolders["Smart"] == ["a"])
    }

    private func folder(_ name: String, _ ids: [String]) -> NotesListing.Folder {
        NotesListing.Folder(id: "f:" + name, name: name, noteIDs: ids)
    }

    @Test func onlyFoldersWhoseNotesAreAllElsewhereAreChecked() {
        let folders = [
            folder("Notes", ["a", "b"]), folder("Work", ["c", "d"]),
            folder("Smart", ["a", "c"]), folder("Empty", []),
        ]
        #expect(TimelineLogic.foldersToCheck(folders).map(\.name) == ["Smart"])
        // A real folder whose notes all match a smart folder can't be told
        // apart without asking Notes, so both are checked.
        let ambiguous = [folder("Daily", ["a"]), folder("Tagged", ["a"])]
        #expect(TimelineLogic.foldersToCheck(ambiguous).map(\.name) == ["Daily", "Tagged"])
    }

    @Test func noteRowsUseTheRealFolderOfSmartFolders() {
        let listing = NotesListing(
            folders: [folder("Notes", ["a"]), folder("Smart", ["a"])],
            titles: ["a": "Alpha"], modified: ["a": Date(timeIntervalSince1970: 5)]
        )
        let rows = TimelineLogic.noteRows(listing, containers: ["f:Smart": "f:Notes"])
        #expect(rows.map(\.containerID) == ["f:Notes", "f:Notes"])
        #expect(rows.allSatisfy { $0.title == "Alpha" && $0.modified == Date(timeIntervalSince1970: 5) })
        let split = TimelineLogic.splitSmartFolders(rows)
        #expect(split.notes.map(\.folder) == ["Notes"])
        #expect(split.smartFolders == ["Smart": ["a"]])
    }

    @Test func realFoldersAreNotSmart() {
        let split = TimelineLogic.splitSmartFolders([row("a", in: "Notes"), row("b", in: "Notes")])
        #expect(split.smartFolders.isEmpty)
        #expect(split.notes.count == 2)
    }
}

@Suite("UI test support")
struct UITestSupportTests {
    @Test func identifiersUseTheLocalDay() {
        // 23:30 in Berlin is already the next day in UTC; the key must stay local.
        let late = item("Late", .note, date(2026, 12, 5, 23, 30))
        #expect(TimelineLogic.dayKey(late.date, calendar: cal) == "2026-12-05")
        #expect(TimelineLogic.dayIdentifier(date(2026, 1, 2), calendar: cal) == "timeline.day.2026-01-02")
        #expect(TimelineLogic.rowIdentifier(late, calendar: cal) == "timeline.row.2026-12-05.Late")
    }

    @Test func fixturesSitOnDistinctDaysFromToday() {
        let today = date(2026, 12, 5, 15, 30)
        let notes = UITestFixtures.notes(today: today, calendar: cal)
        let days = notes.map { TimelineLogic.dayOffset(from: today, to: $0.date, calendar: cal) }
        #expect(days == [0, 2, 3])
        #expect(Set(notes.map(\.title)).count == notes.count)
        #expect(notes.allSatisfy { $0.kind == .note })
    }

    @Test func movingAFixtureNoteOntoAnotherDayKeepsItsTime() {
        let today = date(2026, 12, 5, 15, 30)
        let a = UITestFixtures.notes(today: today, calendar: cal)[0]
        let moved = cal.date(byAdding: .day, value: 1, to: a.date)!
        #expect(TimelineLogic.dayKey(moved, calendar: cal) == "2026-12-06")
        #expect(cal.component(.hour, from: moved) == 10)
    }
}
