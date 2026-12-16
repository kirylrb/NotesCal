import Foundation

/// Pure date, ordering and drag-payload rules behind the timeline. Kept free of
/// EventKit, Notes and UI state so they can be unit-tested (Tests/NotesCalTests).
enum TimelineLogic {
    // MARK: - Date window

    /// Start (inclusive) and end (exclusive) of the timeline for a range.
    static func window(for range: Store.Range, today now: Date, calendar cal: Calendar) -> (start: Date, end: Date) {
        let today = cal.startOfDay(for: now)
        switch range {
        case .thisYear:
            let year = cal.component(.year, from: today)
            let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
            let end = cal.date(from: DateComponents(year: year + 1, month: 1, day: 1))!
            return (start, end)
        case .allTime:
            // Wide EventKit window (avoids unbounded queries).
            let start = cal.date(byAdding: .year, value: -40, to: today)!
            let end = cal.date(byAdding: .year, value: 10, to: today)!
            return (start, end)
        default:
            let start = cal.date(byAdding: .day, value: -(range.daysBack ?? 0), to: today)!
            let end = cal.date(byAdding: .day, value: (range.daysForward ?? 0) + 1, to: today)!
            return (start, end)
        }
    }

    /// When the timeline next changes by itself: the soonest end of an event
    /// still running or to come (it turns done then), or else the next midnight.
    static func nextClockChange(after now: Date, endDates: [Date], calendar cal: Calendar) -> Date {
        let midnight = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: now))!
        let soonestEnd = endDates.lazy.filter { $0 > now }.min()
        return min(soonestEnd ?? midnight, midnight)
    }

    // MARK: - Grouping and order

    /// Within a day: events and reminders first, in time order (all-day ones
    /// first), whatever calendar or priority they have. Then notes, grouped by
    /// priority (Do first, Schedule, Delegate, Avoid) and then by time: a
    /// note's time is when it was edited, not when something happens.
    static func precedes(
        _ a: TimelineItem, _ b: TimelineItem, priority: (TimelineItem) -> NotePriority
    ) -> Bool {
        let aIsNote = a.kind == .note
        let bIsNote = b.kind == .note
        if aIsNote != bIsNote { return bIsNote }
        if aIsNote {
            let pa = priority(a).rawValue
            let pb = priority(b).rawValue
            if pa != pb { return pa < pb }
        }
        if a.isAllDay != b.isAllDay { return a.isAllDay }
        return a.date < b.date
    }

    /// Items grouped into sorted day sections. With `includeEmptyToday`, today
    /// gets a section even with nothing in it (when it lies in the window).
    static func daySections(
        _ items: [TimelineItem],
        window: (start: Date, end: Date),
        today now: Date,
        includeEmptyToday: Bool,
        calendar cal: Calendar,
        priority: (TimelineItem) -> NotePriority
    ) -> [DaySection] {
        var grouped = Dictionary(grouping: items) { cal.startOfDay(for: $0.date) }
        let today = cal.startOfDay(for: now)
        if includeEmptyToday, grouped[today] == nil, today >= window.start, today < window.end {
            grouped[today] = []
        }
        return grouped.keys.sorted().map { day in
            DaySection(day: day, items: grouped[day]!.sorted { precedes($0, $1, priority: priority) })
        }
    }

    // MARK: - Moving by days

    /// Whole calendar days from `date`'s day to `day`'s day (DST-safe).
    static func dayOffset(from date: Date, to day: Date, calendar cal: Calendar) -> Int {
        cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: day)).day ?? 0
    }

    /// Date components moved by whole days, keeping their granularity:
    /// date-only components stay date-only, timed ones keep hour and minute.
    static func shift(_ comps: DateComponents?, byDays days: Int, calendar cal: Calendar) -> DateComponents? {
        guard let comps else { return nil }
        guard let date = cal.date(from: comps),
              let moved = cal.date(byAdding: .day, value: days, to: date) else { return comps }
        let units: Set<Calendar.Component> = comps.hour == nil
            ? [.year, .month, .day]
            : [.year, .month, .day, .hour, .minute]
        var result = cal.dateComponents(units, from: moved)
        result.timeZone = comps.timeZone
        return result
    }

    /// True when moving an item dated `date` to `day` would put it in the past:
    /// a timed item before `now`, a date-only item before today.
    static func isMoveIntoPast(
        _ date: Date, isAllDay: Bool, toDay day: Date, now: Date, calendar cal: Calendar
    ) -> Bool {
        let days = dayOffset(from: date, to: day, calendar: cal)
        guard let moved = cal.date(byAdding: .day, value: days, to: date) else { return false }
        return isAllDay ? cal.startOfDay(for: moved) < cal.startOfDay(for: now) : moved < now
    }

    /// The date to store for a note moved to `moved`; nil when that is back on
    /// the day it was really edited (the override is then cleared).
    static func noteDateOverride(realEditDate real: Date, moved: Date, calendar cal: Calendar) -> Date? {
        cal.isDate(moved, inSameDayAs: real) ? nil : moved
    }

    // MARK: - Notes folders

    /// Folders that may be smart: every note in them is also in another
    /// folder. Any other folder is real, since a smart folder only shows notes
    /// that live in real folders. Only these need Notes' slow container lookup.
    static func foldersToCheck(_ folders: [NotesListing.Folder]) -> [NotesListing.Folder] {
        var counts: [String: Int] = [:]
        for folder in folders {
            for id in Set(folder.noteIDs) { counts[id, default: 0] += 1 }
        }
        return folders.filter { f in
            !f.noteIDs.isEmpty && f.noteIDs.allSatisfy { counts[$0, default: 0] > 1 }
        }
    }

    /// One row per note per folder. `containers` maps a folder id to the id of
    /// the real folder its notes live in, for folders that turned out smart.
    static func noteRows(_ listing: NotesListing, containers: [String: String]) -> [NoteRow] {
        listing.folders.flatMap { folder in
            folder.noteIDs.map { id in
                NoteRow(
                    id: id, title: listing.titles[id] ?? "", modified: listing.modified[id] ?? .distantPast,
                    folder: folder.name, folderID: folder.id, containerID: containers[folder.id] ?? folder.id
                )
            }
        }
    }

    /// Splits Notes' folder listing into real notes and smart folders. A folder
    /// is smart when any of its notes has another folder as its container; its
    /// notes are dropped (they're listed under their real folder too) and kept
    /// only as membership. Each note id is returned once.
    static func splitSmartFolders(_ rows: [NoteRow]) -> (notes: [NoteRow], smartFolders: [String: Set<String>]) {
        let smartIDs = Set(rows.filter { $0.containerID != $0.folderID }.map(\.folderID))
        var smart: [String: Set<String>] = [:]
        var seen = Set<String>()
        var notes: [NoteRow] = []
        for row in rows {
            if smartIDs.contains(row.folderID) {
                smart[row.folder, default: []].insert(row.id)
            } else if seen.insert(row.id).inserted {
                notes.append(row)
            }
        }
        return (notes, smart)
    }

    // MARK: - Drag payloads

    private static let itemPrefix = "notescal-item:"
    private static let priorityPrefix = "notescal-priority:"

    static func dragPayload(for item: TimelineItem) -> String { itemPrefix + item.id }
    static func dragPayload(for p: NotePriority) -> String { priorityPrefix + String(p.rawValue) }

    /// Timeline item id from a drag payload; nil for anything else (e.g. text from other apps).
    static func itemID(fromDragPayload payload: String) -> String? {
        payload.hasPrefix(itemPrefix) ? String(payload.dropFirst(itemPrefix.count)) : nil
    }

    static func priority(fromDragPayload payload: String) -> NotePriority? {
        guard payload.hasPrefix(priorityPrefix),
              let raw = Int(payload.dropFirst(priorityPrefix.count)) else { return nil }
        return NotePriority(rawValue: raw)
    }

    // MARK: - Accessibility identifiers (used by the UI tests)

    /// "2026-12-06": a day as it appears in timeline accessibility identifiers.
    static func dayKey(_ day: Date, calendar cal: Calendar) -> String {
        let c = cal.dateComponents([.year, .month, .day], from: day)
        return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
    }

    /// Identifier of a day header: "timeline.day.2026-12-06".
    static func dayIdentifier(_ day: Date, calendar cal: Calendar) -> String {
        "timeline.day." + dayKey(day, calendar: cal)
    }

    /// Identifier of a row, including the day it is shown under, so a UI test
    /// can tell where a dropped row ended up: "timeline.row.2026-12-06.Title".
    static func rowIdentifier(_ item: TimelineItem, calendar cal: Calendar) -> String {
        "timeline.row." + dayKey(item.date, calendar: cal) + "." + item.title
    }
}
