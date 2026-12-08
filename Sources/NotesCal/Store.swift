import SwiftUI
import AppKit
import EventKit
import os

private let dragLog = Logger(subsystem: "com.example.NotesCal", category: "drag")

@MainActor
final class Store: ObservableObject {
    enum Range: String, CaseIterable, Identifiable {
        case today = "Today"
        case week = "±1 week"
        case month = "±1 month"
        case year = "±1 year"
        case allTime = "All time"
        case past30 = "Past 30 days"
        case upcoming30 = "Next 30 days"
        case pastYear = "Past year"
        case thisYear = "This year"
        case upcomingYear = "Next year"
        var id: String { rawValue }

        /// Fixed day offsets from today. `nil` means calendar-year or unbounded (All time).
        var daysBack: Int? {
            switch self {
            case .today, .upcoming30, .upcomingYear: return 0
            case .week: return 7
            case .month, .past30: return 30
            case .year, .pastYear: return 365
            case .thisYear, .allTime: return nil
            }
        }
        var daysForward: Int? {
            switch self {
            case .today, .past30, .pastYear: return 0
            case .week: return 7
            case .month, .upcoming30: return 30
            case .year, .upcomingYear: return 365
            case .thisYear, .allTime: return nil
            }
        }
    }

    @Published var events: [TimelineItem] = []
    @Published var notes: [TimelineItem] = []
    @Published var reminders: [TimelineItem] = []
    /// Notes smart folder name → ids of the notes it currently shows.
    @Published var smartFolders: [String: Set<String>] = [:]
    @Published var calendarSources: [SourceInfo] = []
    @Published var reminderSources: [SourceInfo] = []
    @Published var selection: String?
    @Published var search = ""
    /// Timeline date range; remembered between launches.
    @Published var range: Range = Store.defaults.string(forKey: "NotesCal.range")
        .flatMap(Range.init(rawValue:)) ?? .month {
        didSet {
            guard oldValue != range else { return }
            Store.defaults.set(range.rawValue, forKey: "NotesCal.range")
            Task { await loadEvents() }
        }
    }
    /// Keys like "cal:Work" / "rem:Groceries" / "folder:Notes" that the user switched off.
    @Published var hidden: Set<String> = []
    @Published var calendarIssue: String?
    @Published var notesIssue: String?
    @Published var remindersIssue: String?
    @Published var isLoading = false
    /// Note sourceIDs the user marked done (local todo state, not in Notes.app).
    @Published var completedNoteIDs: Set<String> = [] {
        didSet { Self.persistCompleted(completedNoteIDs) }
    }
    /// Note sourceID → priority raw value (local; not written into Notes.app).
    @Published var notePriorities: [String: Int] = [:] {
        didSet { Self.persistPriorities(notePriorities) }
    }
    /// When true, completed notes are filtered out of the timeline and All notes lists.
    @Published var hideCompleted = true {
        didSet { Store.defaults.set(hideCompleted, forKey: Self.hideCompletedKey) }
    }
    /// Timeline only: hide all notes from the day list.
    @Published var hideNotesInTimeline = false {
        didSet { Store.defaults.set(hideNotesInTimeline, forKey: Self.hideNotesInTimelineKey) }
    }
    /// Note sourceID → date (seconds since 1970) the user dragged the note to.
    /// Notes.app's modification date is read-only, so this lives in NotesCal only.
    @Published var noteDateOverrides: [String: Double] = [:] {
        didSet { Store.defaults.set(noteDateOverrides, forKey: Self.dateOverridesKey) }
    }
    /// Timeline day currently under a drag (for highlighting), with a per-day
    /// enter/exit count so moving between rows of the same day doesn't flicker.
    @Published private(set) var dropTargetDay: Date?
    /// Timeline item being dragged right now (set when the drag starts), so drop
    /// targets can refuse a drop before it happens.
    var draggedItemID: String?
    /// Sidebar priority row currently under a dragged note.
    @Published var dropTargetPriority: NotePriority?
    private var dropTargetCounts: [Date: Int] = [:]
    @Published var showingNewEvent = false
    @Published var showingNewNote = false
    @Published var itemPendingDelete: TimelineItem?
    /// Bumped after an edit so detail views reload body/title without re-selecting.
    @Published var contentRevision: Int = 0

    /// UI-test mode (NOTESCAL_UI_TEST=1, set by UITests/run-ui-tests.sh): fixed
    /// fixture notes, no Calendar/Notes/Reminders access, and settings kept in a
    /// throwaway defaults domain so the user's own settings are never touched.
    static let isUITest = ProcessInfo.processInfo.environment["NOTESCAL_UI_TEST"] == "1"
    static let defaults: UserDefaults = {
        guard isUITest else { return .standard }
        let suite = "NotesCal.UITests"
        UserDefaults().removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }()

    private let calendarService = CalendarService()
    private let notesService = NotesService()
    private var observer: NSObjectProtocol?
    private var priorityCalendarsReady = false

    private static let completedKey = "NotesCal.completedNoteIDs"
    private static let hideCompletedKey = "NotesCal.hideCompleted"
    private static let hideNotesInTimelineKey = "NotesCal.hideNotesInTimeline"
    private static let prioritiesKey = "NotesCal.notePriorities"
    private static let dateOverridesKey = "NotesCal.noteDateOverrides"
    private static let noteEventsKey = "NotesCal.noteEventIDs"

    /// Note sourceID → identifier of the event it was turned into, so changing
    /// the priority again moves that event instead of making another one.
    private var noteEventIDs: [String: String] =
        Store.defaults.dictionary(forKey: noteEventsKey) as? [String: String] ?? [:] {
        didSet { Store.defaults.set(noteEventIDs, forKey: Self.noteEventsKey) }
    }

    private static let noteSchedulesKey = "NotesCal.noteSchedules"
    private static let eventNotesKey = "NotesCal.eventNoteIDs"

    /// Event sourceID → id of the note made for it with "New note for this
    /// event", so converting the event folds that note in instead of leaving it.
    private var eventNoteIDs: [String: String] =
        Store.defaults.dictionary(forKey: eventNotesKey) as? [String: String] ?? [:] {
        didSet { Store.defaults.set(eventNoteIDs, forKey: Self.eventNotesKey) }
    }

    /// Note sourceID → time and options of the event or reminder it was
    /// converted from (Notes can't store them), used when converting it back.
    private var noteSchedules: [String: NoteSchedule] =
        (Store.defaults.data(forKey: noteSchedulesKey))
            .flatMap { try? JSONDecoder().decode([String: NoteSchedule].self, from: $0) } ?? [:] {
        didSet {
            Store.defaults.set(try? JSONEncoder().encode(noteSchedules), forKey: Self.noteSchedulesKey)
        }
    }

    init() {
        if let saved = Store.defaults.array(forKey: Self.completedKey) as? [String] {
            completedNoteIDs = Set(saved)
        }
        if Store.defaults.object(forKey: Self.hideCompletedKey) != nil {
            hideCompleted = Store.defaults.bool(forKey: Self.hideCompletedKey)
        }
        if Store.defaults.object(forKey: Self.hideNotesInTimelineKey) != nil {
            hideNotesInTimeline = Store.defaults.bool(forKey: Self.hideNotesInTimelineKey)
        }
        if let saved = Store.defaults.dictionary(forKey: Self.prioritiesKey) as? [String: Int] {
            notePriorities = saved
        }
        if let saved = Store.defaults.dictionary(forKey: Self.dateOverridesKey) as? [String: Double] {
            noteDateOverrides = saved
        }
        // Reload events whenever Calendar data changes anywhere on the system.
        observer = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in await self?.loadEvents() }
        }
    }

    deinit {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    // MARK: - Loading

    var window: (start: Date, end: Date) {
        TimelineLogic.window(for: range, today: Date(), calendar: .current)
    }

    func refresh() async {
        if Self.isUITest {
            notes = UITestFixtures.notes(today: Date(), calendar: .current).map(applyingDateOverride)
            return
        }
        isLoading = true
        defer { isLoading = false }
        async let e: Void = loadEvents()
        async let n: Void = loadNotes()
        await e
        await n
    }

    func loadEvents() async {
        guard !Self.isUITest else { return }
        guard await calendarService.requestAccess() else {
            calendarIssue = "Calendar access is off. Allow NotesCal under Privacy & Security → Calendars."
            events = []
            return
        }
        calendarIssue = nil
        if !priorityCalendarsReady {
            priorityCalendarsReady = true
            do {
                for p in NotePriority.allCases { _ = try priorityCalendarID(p) }
            } catch {
                calendarIssue = "Couldn't create the priority calendars: " + error.localizedDescription
            }
        }
        calendarSources = calendarService.sources()
        let w = window
        events = calendarService.events(from: w.start, to: w.end)
        await loadReminders()
    }

    /// Called from loadEvents: EventKit's change notification and the date
    /// range cover both calendars and reminders.
    func loadReminders() async {
        guard !Self.isUITest else { return }
        guard await calendarService.requestReminderAccess() else {
            remindersIssue = "Reminders access is off. Allow NotesCal under Privacy & Security → Reminders."
            reminders = []
            reminderSources = []
            return
        }
        remindersIssue = nil
        reminderSources = calendarService.reminderSources()
        let w = window
        reminders = await calendarService.reminders(from: w.start, to: w.end)
    }

    func loadNotes() async {
        guard !Self.isUITest else { return }
        do {
            let snapshot = try await notesService.fetchNotes()
            notes = snapshot.notes.map(applyingDateOverride)
            smartFolders = snapshot.smartFolders
            notesIssue = nil
        } catch {
            notesIssue = error.localizedDescription
        }
    }

    // MARK: - Unified timeline

    /// Notes folders and smart folders together, by name (smart ones get a gear).
    var noteSources: [SourceInfo] {
        let folders = Set(notes.map(\.container)).map {
            SourceInfo(key: "folder:" + $0, name: $0, color: .notesFolder)
        }
        let smart = smartFolders.keys.map {
            SourceInfo(key: "smart:" + $0, name: $0, color: .notesFolder, isSmartFolder: true)
        }
        return (folders + smart).sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    func visibility(for key: String) -> Binding<Bool> {
        Binding(
            get: { !self.hidden.contains(key) },
            set: { on in
                if on { self.hidden.remove(key) } else { self.hidden.insert(key) }
            }
        )
    }

    private func matchesSearch(_ item: TimelineItem) -> Bool {
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return true }
        return [item.title, item.container, item.location ?? "", item.detailText ?? ""]
            .contains { $0.localizedCaseInsensitiveContains(q) }
    }

    /// Events in the current range from calendars that are switched on.
    private var visibleEvents: [TimelineItem] {
        events.filter { !hidden.contains("cal:" + $0.container) }
    }

    /// Notes in the date window that pass the folder, priority and completed filters.
    private var visibleNotes: [TimelineItem] {
        if hideNotesInTimeline { return [] }
        let w = window
        return notes.filter { note in
            guard note.date >= w.start && note.date < w.end else { return false }
            if hidden.contains("folder:" + note.container) { return false }
            // A smart folder switched off hides the notes it shows.
            if smartFolders.contains(where: { hidden.contains("smart:" + $0.key) && $0.value.contains(note.sourceID) }) {
                return false
            }
            // A priority calendar switched off also hides notes with that priority.
            if hidden.contains("cal:" + notePriority(for: note).title) { return false }
            if hideCompleted && isNoteCompleted(note) { return false }
            return true
        }
    }

    /// Reminders from lists that are switched on (done ones follow "Hide completed").
    private var visibleReminders: [TimelineItem] {
        reminders.filter {
            !hidden.contains("rem:" + $0.container) && !(hideCompleted && $0.isCompleted)
        }
    }

    /// Events, reminders and notes shown in the Timeline, after search.
    private var mixedVisibleItems: [TimelineItem] {
        (visibleEvents + visibleReminders + visibleNotes)
            .filter { matchesSearch($0) }
    }


    /// Day-grouped list for Timeline.
    var sections: [DaySection] {
        TimelineLogic.daySections(
            mixedVisibleItems,
            window: window,
            today: Date(),
            includeEmptyToday: search.isEmpty,
            calendar: .current,
            priority: notePriority(for:)
        )
    }

    func item(withID id: String?) -> TimelineItem? {
        guard let id else { return nil }
        return events.first { $0.id == id }
            ?? reminders.first { $0.id == id }
            ?? notes.first { $0.id == id }
    }

    // MARK: - Linking events and notes

    private func norm(_ s: String) -> String {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func related(to item: TimelineItem, in pool: [TimelineItem]) -> [TimelineItem] {
        let t = norm(item.title)
        guard t.count >= 4 else { return [] }
        return pool
            .filter { candidate in
                let c = norm(candidate.title)
                return c.count >= 4 && (c.contains(t) || t.contains(c))
            }
            .sorted {
                abs($0.date.timeIntervalSince(item.date)) < abs($1.date.timeIntervalSince(item.date))
            }
            .prefix(8)
            .map { $0 }
    }

    func relatedNotes(for event: TimelineItem) -> [TimelineItem] { related(to: event, in: notes) }
    func relatedEvents(for note: TimelineItem) -> [TimelineItem] { related(to: note, in: events) }

    // MARK: - Actions

    func noteBody(for note: TimelineItem) async throws -> String {
        if Self.isUITest { return note.detailText ?? "" }
        var text = try await notesService.plaintext(ofNoteID: note.sourceID)
        // Notes repeats the title as the first line; drop it since the detail view shows it.
        if text.hasPrefix(note.title) {
            text.removeFirst(note.title.count)
        }
        // Plaintext can still contain leftover markup for attachments/images.
        text = NotesService.stripResidualMarkup(text)
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Ordered text/image blocks for a note (images de-duplicated, document order).
    func noteBlocks(for note: TimelineItem) async throws -> [NoteBlock] {
        if Self.isUITest { return [.text(note.detailText ?? "")] }
        return try await notesService.noteBlocks(ofNoteID: note.sourceID)
    }

    /// Title of the note "New note for this event" makes.
    private static func eventNoteTitle(for event: TimelineItem) -> String {
        "\(event.title) — \(event.date.formatted(date: .abbreviated, time: .omitted))"
    }

    func createNote(for event: TimelineItem) async {
        let day = event.date.formatted(date: .abbreviated, time: .omitted)
        let title = Self.eventNoteTitle(for: event)
        var lines: [String] = []
        if event.isAllDay {
            lines.append("When: \(day) (all day)")
        } else {
            lines.append("When: \(event.date.formatted(date: .abbreviated, time: .shortened))")
        }
        if let loc = event.location, !loc.isEmpty { lines.append("Where: \(loc)") }
        lines.append("Calendar: \(event.container)")

        do {
            let id = try await notesService.createNote(title: title, lines: lines)
            guard !id.isEmpty else { return }
            eventNoteIDs[event.sourceID] = id
            let item = TimelineItem(
                id: "note:\(id)", kind: .note, sourceID: id,
                title: title, date: Date(), container: "Notes", color: .yellow
            )
            notes.insert(item, at: 0)
            selection = item.id
        } catch {
            notesIssue = error.localizedDescription
        }
    }

    // MARK: - Converting between events, notes and reminders

    /// Turns an item into another kind, carrying over its title, text, time
    /// (all-day or not, end), location, link, alarms, repeat rules, priority and
    /// done state where the target can hold them. Once the new item exists the
    /// original is removed (for a repeating event, only this occurrence), and so
    /// are copies NotesCal made of it (see `linkedCopies`), so nothing is left twice.
    func convert(_ item: TimelineItem, to target: ItemKind) async {
        guard item.kind != target, !Self.isUITest else { return }
        do {
            var content = try await convertedContent(of: item)
            let copies = linkedCopies(of: item)
            // Text typed into a note made for this event moves into the new item.
            for note in copies.fold {
                let body = ItemConversion.strippingEventNoteHeader(
                    (try? await noteBody(for: note)) ?? ""
                )
                content.notes = ItemConversion.appending(body, to: content.notes)
            }
            let newID: String
            switch target {
            case .event:
                guard await calendarService.requestAccess() else {
                    calendarIssue = "Calendar access is off. Allow NotesCal under Privacy & Security → Calendars."
                    return
                }
                newID = try calendarService.createEvent(from: content)
            case .reminder:
                guard await calendarService.requestReminderAccess() else {
                    remindersIssue = "Reminders access is off. Allow NotesCal under Privacy & Security → Reminders."
                    return
                }
                newID = try calendarService.createReminder(from: content)
            case .note:
                newID = try await createNote(from: content)
            }

            do {
                try await deleteItem(item)
            } catch {
                report("Made the \(target.displayName.lowercased()), but couldn't remove the original: "
                       + error.localizedDescription, for: item.kind)
            }
            for copy in copies.fold + copies.drop {
                do {
                    try await deleteItem(copy)
                } catch {
                    report("Couldn't remove “\(copy.title)”: " + error.localizedDescription, for: copy.kind)
                }
            }
            if let eventID = copies.eventID {
                try? calendarService.deleteEvent(identifier: eventID)
            }
            eventNoteIDs.removeValue(forKey: item.sourceID)
            switch target {
            case .event: await loadEvents()
            case .reminder: await loadReminders()
            case .note: await loadNotes()
            }
            contentRevision += 1
            selection = newID
        } catch {
            report(error.localizedDescription, for: target)
        }
    }

    /// Items NotesCal made from `item` that would be left as duplicates:
    /// `fold` – notes made with "New note for this event" (their text is kept);
    /// `drop` – done notes this event was made from by setting a priority;
    /// `eventID` – the event a note was turned into by setting its priority.
    private func linkedCopies(of item: TimelineItem) -> (fold: [TimelineItem], drop: [TimelineItem], eventID: String?) {
        switch item.kind {
        case .event:
            let linkedID = eventNoteIDs[item.sourceID]
            let title = Self.eventNoteTitle(for: item)
            let fold = notes.filter { $0.sourceID == linkedID || $0.title == title }
            let drop = notes.filter { note in
                noteEventIDs[note.sourceID] == item.sourceID
                    && !fold.contains { $0.sourceID == note.sourceID }
            }
            return (fold, drop, nil)
        case .note:
            return ([], [], noteEventIDs[item.sourceID])
        case .reminder:
            return ([], [], nil)
        }
    }

    private func report(_ message: String, for kind: ItemKind) {
        switch kind {
        case .event: calendarIssue = message
        case .reminder: remindersIssue = message
        case .note: notesIssue = message
        }
    }

    private func convertedContent(of item: TimelineItem) async throws -> ConvertedContent {
        switch item.kind {
        case .event:
            guard await calendarService.requestAccess() else { throw CalendarEditError.notFound }
            return try calendarService.content(ofEvent: item.sourceID, occurrenceStart: item.date)
        case .reminder:
            guard await calendarService.requestReminderAccess() else { throw CalendarEditError.reminderNotFound }
            return try calendarService.content(ofReminder: item.sourceID)
        case .note:
            let body = try await noteBody(for: item)
            var c = ConvertedContent(
                title: item.title,
                notes: body,
                start: Calendar.current.startOfDay(for: item.date),
                isAllDay: true,
                containerName: item.container,
                sourceKind: .note
            )
            c.isCompleted = isNoteCompleted(item)
            c.reminderPriority = ItemConversion.reminderPriority(for: notePriority(for: item))
            if var s = noteSchedules[item.sourceID] {
                // Moved in NotesCal since: follow it to the new day.
                if item.originalDate != nil {
                    s = ItemConversion.shifted(s, toDay: item.date, calendar: .current)
                }
                c.start = s.start
                c.end = s.end
                c.isAllDay = s.isAllDay
                c.location = s.location
                c.url = s.url
                c.notes = ItemConversion.strippingHeader(s.header, from: body)
                c.reminderPriority = notePriorities[item.sourceID] == nil
                    ? s.reminderPriority : c.reminderPriority
                c.alarms = s.alarmOffsets.map { EKAlarm(relativeOffset: $0) }
                    + s.alarmDates.map { EKAlarm(absoluteDate: $0) }
            }
            if c.notes?.isEmpty == true { c.notes = nil }
            return c
        }
    }

    /// New note with the content's text under a header with its time and
    /// details; the time and options are also kept locally for converting back.
    /// Returns the note's TimelineItem id.
    private func createNote(from c: ConvertedContent) async throws -> String {
        let header = ItemConversion.noteHeader(for: c)
        let id = try await notesService.createNote(
            title: c.title, lines: ItemConversion.noteLines(header: header, notes: c.notes)
        )
        guard !id.isEmpty else { throw CalendarEditError.notFound }
        noteSchedules[id] = NoteSchedule(
            start: c.start,
            end: c.end,
            isAllDay: c.isAllDay,
            location: c.location,
            url: c.url,
            alarmOffsets: c.alarms.filter { $0.absoluteDate == nil }.map(\.relativeOffset),
            alarmDates: c.alarms.compactMap(\.absoluteDate),
            reminderPriority: c.reminderPriority,
            header: header
        )
        if c.isCompleted { completedNoteIDs.insert(id) }
        let priority = ItemConversion.notePriority(forReminderPriority: c.reminderPriority)
        if priority != .schedule { notePriorities[id] = priority.rawValue }
        // Show the note on the item's day rather than today (its edit date).
        if let override = TimelineLogic.noteDateOverride(realEditDate: Date(), moved: c.start, calendar: .current) {
            noteDateOverrides[id] = override.timeIntervalSince1970
        }
        return "note:\(id)"
    }

    // MARK: - Todo (completed notes)

    func isNoteCompleted(_ note: TimelineItem) -> Bool {
        completedNoteIDs.contains(note.sourceID)
    }

    func setNoteCompleted(_ note: TimelineItem, completed: Bool) {
        if completed {
            completedNoteIDs.insert(note.sourceID)
        } else {
            completedNoteIDs.remove(note.sourceID)
        }
        objectWillChange.send()
    }

    func toggleNoteCompleted(_ note: TimelineItem) {
        setNoteCompleted(note, completed: !isNoteCompleted(note))
    }
    func notePriority(for item: TimelineItem) -> NotePriority {
        guard item.kind == .note else { return .schedule }
        if let raw = notePriorities[item.sourceID], let p = NotePriority(rawValue: raw) {
            return p
        }
        return .schedule
    }

    /// Sets a note's priority and immediately puts it on the calendar named
    /// after that priority (see `convertToEvent`).
    func setNotePriority(_ priority: NotePriority, for item: TimelineItem) {
        guard item.kind == .note else { return }
        storePriority(priority, for: item)
        Task { await convertToEvent(item) }
    }

    private func storePriority(_ priority: NotePriority, for item: TimelineItem) {
        var next = notePriorities
        if priority == .schedule {
            // Default: drop explicit storage to keep the map small.
            next.removeValue(forKey: item.sourceID)
        } else {
            next[item.sourceID] = priority.rawValue
        }
        notePriorities = next
    }

    private static func persistPriorities(_ map: [String: Int]) {
        Store.defaults.set(map, forKey: prioritiesKey)
    }



    private static func persistCompleted(_ ids: Set<String>) {
        Store.defaults.set(Array(ids), forKey: completedKey)
    }

    // MARK: - Priority filter and note → event conversion

    private func priorityCalendarID(_ p: NotePriority) throws -> String {
        try calendarService.calendarIdentifier(named: p.title, color: NSColor(p.color).cgColor)
    }

    /// Puts a note on the calendar named after its priority: moves the event made
    /// from it earlier, or creates an all-day event on the note's Timeline day
    /// (with the note's text). Then marks the note done.
    func convertToEvent(_ note: TimelineItem) async {
        guard note.kind == .note else { return }
        guard await calendarService.requestAccess() else {
            calendarIssue = "Calendar access is off. Allow NotesCal under Privacy & Security → Calendars."
            return
        }
        let p = notePriority(for: note)
        do {
            let calendarID = try priorityCalendarID(p)
            var eventID = noteEventIDs[note.sourceID]
            if let existing = eventID,
               try !calendarService.moveEvent(identifier: existing, toCalendar: calendarID) {
                eventID = nil   // deleted in Calendar since; make a new one
            }
            if eventID == nil {
                let body = (try? await noteBody(for: note)) ?? ""
                let day = Calendar.current.startOfDay(for: note.date)
                let created = try calendarService.createEvent(
                    title: note.title,
                    location: nil,
                    notes: body.isEmpty ? nil : body,
                    start: day,
                    end: day,
                    isAllDay: true,
                    calendarIdentifier: calendarID
                )
                eventID = created.sourceID
                noteEventIDs[note.sourceID] = created.sourceID
            }
            setNoteCompleted(note, completed: true)
            let wasSelected = selection == note.id
            await loadEvents()
            contentRevision += 1
            if wasSelected, let match = events.first(where: { $0.sourceID == eventID }) {
                selection = match.id
            }
        } catch {
            calendarIssue = error.localizedDescription
        }
    }

    /// Notes dropped on a sidebar priority calendar become events in that priority's calendar.
    func handlePriorityDrop(_ payloads: [String], onto p: NotePriority) -> Bool {
        dropTargetPriority = nil
        let items = payloads
            .compactMap { TimelineLogic.itemID(fromDragPayload: $0).flatMap(item(withID:)) }
            .filter { $0.kind == .note }
        guard !items.isEmpty else { return false }
        for note in items { setNotePriority(p, for: note) }
        return true
    }

    // MARK: - Drag and drop


    /// What a timeline row puts on the drag pasteboard.
    static func dragPayload(for item: TimelineItem) -> String { TimelineLogic.dragPayload(for: item) }
    /// What a sidebar priority calendar row puts on the drag pasteboard.
    static func dragPayload(for p: NotePriority) -> String { TimelineLogic.dragPayload(for: p) }

    /// Whether the item being dragged may be dropped on `day`. Reminders can't
    /// be moved into the past (the cursor shows "not allowed" there).
    func canDrop(onto day: Date) -> Bool {
        guard let dragged = item(withID: draggedItemID), dragged.kind == .reminder else { return true }
        return !TimelineLogic.isMoveIntoPast(
            dragged.date, isAllDay: dragged.isAllDay, toDay: day, now: Date(), calendar: .current
        )
    }

    func setDropTarget(_ day: Date, targeted: Bool) {
        let n = max(0, (dropTargetCounts[day] ?? 0) + (targeted ? 1 : -1))
        dropTargetCounts[day] = n == 0 ? nil : n
        let current = dropTargetCounts.keys.first
        if dropTargetDay != current { dropTargetDay = current }
    }

    /// Handles a drop onto a timeline day (or onto a row in it). Timeline rows
    /// move to that day; a priority calendar dropped on a note row sets the
    /// note's priority. Returns false for foreign drags.
    func handleDrop(_ payloads: [String], onto day: Date, row: TimelineItem? = nil) -> Bool {
        dropTargetCounts = [:]
        dropTargetDay = nil
        if let priority = payloads.lazy.compactMap(TimelineLogic.priority(fromDragPayload:)).first {
            guard let row, row.kind == .note else { return false }
            setNotePriority(priority, for: row)
            return true
        }
        let items = payloads.compactMap { TimelineLogic.itemID(fromDragPayload: $0).flatMap(item(withID:)) }
        draggedItemID = nil
        guard !items.isEmpty else { return false }
        Task {
            for item in items { await move(item, toDay: day) }
        }
        return true
    }

    /// Moves an event (in Calendar), a reminder (its due date) or a note (local
    /// date override) to another day, keeping its time of day.
    func move(_ item: TimelineItem, toDay day: Date) async {
        let cal = Calendar.current
        let days = TimelineLogic.dayOffset(from: item.date, to: day, calendar: cal)
        dragLog.notice("move \(item.kind.rawValue, privacy: .public) from \(item.date.formatted(), privacy: .public) to day \(day.formatted(date: .abbreviated, time: .omitted), privacy: .public): \(days, privacy: .public) days")
        guard days != 0 else { return }

        switch item.kind {
        case .event:
            guard await calendarService.requestAccess() else { return }
            do {
                let start = try calendarService.moveEvent(
                    sourceID: item.sourceID, occurrenceStart: item.date, byDays: days
                )
                let wasSelected = selection == item.id
                await loadEvents()
                contentRevision += 1
                let newID = "event:\(item.sourceID)@\(start.timeIntervalSince1970)"
                if wasSelected, events.contains(where: { $0.id == newID }) { selection = newID }
            } catch {
                calendarIssue = error.localizedDescription
            }
        case .reminder:
            if TimelineLogic.isMoveIntoPast(item.date, isAllDay: item.isAllDay, toDay: day, now: Date(), calendar: cal) {
                return
            }
            guard await calendarService.requestReminderAccess() else { return }
            do {
                try calendarService.moveReminder(id: item.sourceID, byDays: days)
                await loadReminders()
                contentRevision += 1
            } catch {
                remindersIssue = error.localizedDescription
            }
        case .note:
            let newDate = cal.date(byAdding: .day, value: days, to: item.date)!
            setNoteDate(item, to: newDate)
        }
    }

    /// Sets (or, when it lands back on the real edit day, clears) a note's date override.
    func setNoteDate(_ note: TimelineItem, to date: Date) {
        var next = noteDateOverrides
        next[note.sourceID] = TimelineLogic.noteDateOverride(
            realEditDate: note.originalDate ?? note.date, moved: date, calendar: .current
        )?.timeIntervalSince1970
        noteDateOverrides = next
        notes = notes.map { $0.sourceID == note.sourceID ? applyingDateOverride(restoringOriginal($0)) : $0 }
        contentRevision += 1
    }

    func resetNoteDate(_ note: TimelineItem) {
        guard let real = note.originalDate else { return }
        setNoteDate(note, to: real)
    }

    private func restoringOriginal(_ note: TimelineItem) -> TimelineItem {
        guard let real = note.originalDate else { return note }
        return note.withDate(real, originalDate: nil)
    }

    private func applyingDateOverride(_ note: TimelineItem) -> TimelineItem {
        guard let t = noteDateOverrides[note.sourceID] else { return note }
        return note.withDate(Date(timeIntervalSince1970: t), originalDate: note.date)
    }

    // MARK: - Create / delete

    var writableCalendarOptions: [(title: String, identifier: String)] {
        calendarService.writableCalendars()
    }

    var defaultCalendarIdentifier: String? {
        calendarService.defaultCalendarIdentifier()
    }

    func createEvent(
        title: String,
        location: String?,
        notes: String?,
        start: Date,
        end: Date,
        isAllDay: Bool,
        calendarIdentifier: String?
    ) async throws {
        guard await calendarService.requestAccess() else {
            throw CalendarEditError.noCalendar
        }
        let created = try calendarService.createEvent(
            title: title,
            location: location,
            notes: notes,
            start: start,
            end: end,
            isAllDay: isAllDay,
            calendarIdentifier: calendarIdentifier
        )
        await loadEvents()
        contentRevision += 1
        selection = created.id
        // If the new event falls outside the current window, still select it after reload
        // by matching sourceID.
        if item(withID: selection) == nil,
           let match = events.first(where: { $0.sourceID == created.sourceID }) {
            selection = match.id
        }
        showingNewEvent = false
    }

    func createBlankNote(title: String, body: String) async throws {
        let id = try await notesService.createNote(
            title: title,
            lines: body.isEmpty ? [] : body.components(separatedBy: "\n")
        )
        guard !id.isEmpty else { return }
        await loadNotes()
        contentRevision += 1
        if let updated = notes.first(where: { $0.sourceID == id }) {
            selection = updated.id
        } else {
            selection = "note:\(id)"
        }
        showingNewNote = false
    }

    /// Notes marked done, checked-off reminders, and events that have ended.
    func isDone(_ item: TimelineItem) -> Bool {
        switch item.kind {
        case .note: return isNoteCompleted(item)
        case .event: return item.hasEnded
        case .reminder: return item.isCompleted
        }
    }

    /// Done items (completed notes, ended events, checked-off reminders) are deleted right away;
    /// anything else asks for confirmation first.
    func requestDelete(_ item: TimelineItem) {
        if isDone(item) {
            performDelete(item)
        } else {
            itemPendingDelete = item
        }
    }

    func performDelete(_ item: TimelineItem) {
        Task {
            do {
                try await deleteItem(item)
            } catch {
                switch item.kind {
                case .event: calendarIssue = error.localizedDescription
                case .reminder: remindersIssue = error.localizedDescription
                case .note: notesIssue = error.localizedDescription
                }
            }
        }
    }

    func deleteItem(_ item: TimelineItem) async throws {
        switch item.kind {
        case .event:
            guard await calendarService.requestAccess() else {
                throw CalendarEditError.notFound
            }
            try calendarService.deleteEvent(sourceID: item.sourceID, occurrenceStart: item.date)
            if selection == item.id { selection = nil }
            await loadEvents()
        case .reminder:
            try calendarService.deleteReminder(id: item.sourceID)
            if selection == item.id { selection = nil }
            await loadReminders()
        case .note:
            try await notesService.deleteNote(id: item.sourceID)
            completedNoteIDs.remove(item.sourceID)
            noteEventIDs.removeValue(forKey: item.sourceID)
            noteSchedules.removeValue(forKey: item.sourceID)
            noteDateOverrides.removeValue(forKey: item.sourceID)
            if selection == item.id { selection = nil }
            await loadNotes()
        }
        contentRevision += 1
        itemPendingDelete = nil
    }

    /// Best effort: Reminders' URL scheme; falls back to just opening the app.
    func openInReminders(_ reminder: TimelineItem) {
        if let url = URL(string: "x-apple-reminderkit://REMCDReminder/\(reminder.sourceID)"),
           NSWorkspace.shared.open(url) {
            return
        }
        NSWorkspace.shared.open(URL(fileURLWithPath: "/System/Applications/Reminders.app"))
    }

    func openInNotes(_ note: TimelineItem) {
        Task { await notesService.open(noteID: note.sourceID) }
    }

    /// Best effort: Calendar's ical:// URL scheme.
    func openInCalendar(_ event: TimelineItem) {
        let encoded = event.sourceID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? event.sourceID
        if let url = URL(string: "ical://ekevent/\(encoded)?method=show&options=more") {
            NSWorkspace.shared.open(url)
        }
    }
}
