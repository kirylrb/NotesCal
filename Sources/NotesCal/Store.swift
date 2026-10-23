import SwiftUI
import AppKit
import EventKit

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

    enum Scope: String, CaseIterable, Identifiable {
        case timeline = "Timeline"
        case notes = "Notes"
        var id: String { rawValue }

        var windowTitle: String {
            switch self {
            case .timeline: return "Timeline"
            case .notes: return "Notes"
            }
        }

        var emoji: String {
            switch self {
            case .timeline: return "🗓️"
            case .notes: return "📝"
            }
        }

        /// Timeline shows calendars + notes; Notes is the folder browser.
        var showsMixedList: Bool { self == .timeline }

        func label(showIcon: Bool) -> String {
            showIcon ? "\(emoji) \(rawValue)" : rawValue
        }
    }

    enum NoteSort: String, CaseIterable, Identifiable {
        case recent = "Recently edited"
        case title = "Title"
        var id: String { rawValue }
    }

    @Published var events: [TimelineItem] = []
    @Published var notes: [TimelineItem] = []
    @Published var calendarSources: [SourceInfo] = []
    @Published var selection: String?
    @Published var search = ""
    /// Timeline = day-by-day events + notes. All notes = every note, ignoring dates.
    @Published var scope: Scope = .timeline {
        didSet { if oldValue != scope { selection = nil } }
    }
    @Published var noteSort: NoteSort = .recent
    /// Show emoji icons next to Timeline / All notes in the sidebar.
    @Published var showViewIcons: Bool = UserDefaults.standard.object(forKey: "NotesCal.showViewIcons") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showViewIcons, forKey: "NotesCal.showViewIcons") }
    }
    /// All notes view: the folder picked in the sidebar (allFoldersTag = every folder).
    @Published var folderSelection: String = allFoldersTag {
        didSet {
            guard oldValue != folderSelection else { return }
            if let item = item(withID: selection), item.kind == .note,
               folderSelection != allFoldersTag, item.container != folderSelection {
                selection = nil
            }
        }
    }
    @Published var range: Range = .month {
        didSet {
            if oldValue != range { Task { await loadEvents() } }
        }
    }
    /// Keys like "cal:Work" / "folder:Notes" that the user switched off.
    @Published var hidden: Set<String> = []
    @Published var calendarIssue: String?
    @Published var notesIssue: String?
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
        didSet { UserDefaults.standard.set(hideCompleted, forKey: Self.hideCompletedKey) }
    }
    /// Timeline only: hide all notes from the day list.
    @Published var hideNotesInTimeline = false {
        didSet { UserDefaults.standard.set(hideNotesInTimeline, forKey: Self.hideNotesInTimelineKey) }
    }
    @Published var eventBeingEdited: TimelineItem?
    @Published var noteBeingEdited: TimelineItem?
    @Published var showingNewEvent = false
    @Published var showingNewNote = false
    @Published var itemPendingDelete: TimelineItem?
    /// Bumped after an edit so detail views reload body/title without re-selecting.
    @Published var contentRevision: Int = 0

    private let calendarService = CalendarService()
    private let notesService = NotesService()
    private var observer: NSObjectProtocol?

    private static let completedKey = "NotesCal.completedNoteIDs"
    private static let hideCompletedKey = "NotesCal.hideCompleted"
    private static let hideNotesInTimelineKey = "NotesCal.hideNotesInTimeline"
    private static let prioritiesKey = "NotesCal.notePriorities"

    init() {
        if let saved = UserDefaults.standard.array(forKey: Self.completedKey) as? [String] {
            completedNoteIDs = Set(saved)
        }
        if UserDefaults.standard.object(forKey: Self.hideCompletedKey) != nil {
            hideCompleted = UserDefaults.standard.bool(forKey: Self.hideCompletedKey)
        }
        if UserDefaults.standard.object(forKey: Self.hideNotesInTimelineKey) != nil {
            hideNotesInTimeline = UserDefaults.standard.bool(forKey: Self.hideNotesInTimelineKey)
        }
        if let saved = UserDefaults.standard.dictionary(forKey: Self.prioritiesKey) as? [String: Int] {
            notePriorities = saved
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
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        if range == .thisYear {
            let year = cal.component(.year, from: today)
            let start = cal.date(from: DateComponents(year: year, month: 1, day: 1))!
            let end = cal.date(from: DateComponents(year: year + 1, month: 1, day: 1))!
            return (start, end)
        }
        if range == .allTime {
            // Wide EventKit window (avoids unbounded queries).
            let start = cal.date(byAdding: .year, value: -40, to: today)!
            let end = cal.date(byAdding: .year, value: 10, to: today)!
            return (start, end)
        }
        let start = cal.date(byAdding: .day, value: -(range.daysBack ?? 0), to: today)!
        let end = cal.date(byAdding: .day, value: (range.daysForward ?? 0) + 1, to: today)!
        return (start, end)
    }

    func refresh() async {
        isLoading = true
        defer { isLoading = false }
        async let e: Void = loadEvents()
        async let n: Void = loadNotes()
        await e
        await n
    }

    func loadEvents() async {
        guard await calendarService.requestAccess() else {
            calendarIssue = "Calendar access is off. Allow NotesCal under Privacy & Security → Calendars."
            events = []
            return
        }
        calendarIssue = nil
        calendarSources = calendarService.sources()
        let w = window
        events = calendarService.events(from: w.start, to: w.end)
    }

    func loadNotes() async {
        do {
            notes = try await notesService.fetchNotes()
            notesIssue = nil
            if folderSelection != allFoldersTag,
               !notes.contains(where: { $0.container == folderSelection }) {
                folderSelection = allFoldersTag
            }
        } catch {
            notesIssue = error.localizedDescription
        }
    }

    // MARK: - Unified timeline

    var noteSources: [SourceInfo] {
        Set(notes.map(\.container)).sorted().map {
            SourceInfo(key: "folder:" + $0, name: $0, color: .yellow)
        }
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

    /// Visible events for the current range/filters (shared by All + Timeline).
    private var visibleEvents: [TimelineItem] {
        events.filter { !hidden.contains("cal:" + $0.container) }
    }

    /// Visible notes in the date window (respects folder filters, completed, Timeline hide).
    private func visibleNotes(inRange: Bool, respectTimelineHide: Bool) -> [TimelineItem] {
        if respectTimelineHide, scope == .timeline, hideNotesInTimeline {
            return []
        }
        let w = window
        return notes.filter { note in
            if inRange {
                guard note.date >= w.start && note.date < w.end else { return false }
            }
            if hidden.contains("folder:" + note.container) { return false }
            if hideCompleted && isNoteCompleted(note) { return false }
            return true
        }
    }

    /// Mixed events + notes after search (All / Timeline data source).
    private var mixedVisibleItems: [TimelineItem] {
        (visibleEvents + visibleNotes(inRange: true, respectTimelineHide: true))
            .filter { matchesSearch($0) }
    }

    /// Sort: note priority first among notes, all-day first, then by date.
    private func compareForTimeline(_ a: TimelineItem, _ b: TimelineItem, newestFirst: Bool) -> Bool {
        if a.kind == .note && b.kind == .note {
            let pa = notePriority(for: a).rawValue
            let pb = notePriority(for: b).rawValue
            if pa != pb { return pa < pb }
        }
        if a.isAllDay != b.isAllDay { return a.isAllDay }
        if newestFirst {
            return a.date > b.date
        }
        return a.date < b.date
    }

    /// Day-grouped list for Timeline.
    var sections: [DaySection] {
        let cal = Calendar.current
        let w = window
        var grouped = Dictionary(grouping: mixedVisibleItems) { cal.startOfDay(for: $0.date) }

        let today = cal.startOfDay(for: Date())
        if search.isEmpty, grouped[today] == nil, today >= w.start, today < w.end {
            grouped[today] = []
        }

        return grouped.keys.sorted().map { day in
            let sorted = grouped[day]!.sorted { compareForTimeline($0, $1, newestFirst: false) }
            return DaySection(day: day, items: sorted)
        }
    }


    /// Notes browser (folder selection, no date window).
    var allNotesItems: [TimelineItem] {
        notes
            .filter {
                (folderSelection == allFoldersTag || $0.container == folderSelection)
                    && matchesSearch($0)
                    && !(hideCompleted && isNoteCompleted($0))
            }
            .sorted { a, b in
                let pa = notePriority(for: a).rawValue
                let pb = notePriority(for: b).rawValue
                if pa != pb { return pa < pb }
                switch noteSort {
                case .recent: return a.date > b.date
                case .title: return a.title.localizedCaseInsensitiveCompare(b.title) == .orderedAscending
                }
            }
    }

    func item(withID id: String?) -> TimelineItem? {
        guard let id else { return nil }
        return events.first { $0.id == id } ?? notes.first { $0.id == id }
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
        try await notesService.noteBlocks(ofNoteID: note.sourceID)
    }

    func createNote(for event: TimelineItem) async {
        let day = event.date.formatted(date: .abbreviated, time: .omitted)
        let title = "\(event.title) — \(day)"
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

    func setNotePriority(_ priority: NotePriority, for item: TimelineItem) {
        guard item.kind == .note else { return }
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
        UserDefaults.standard.set(map, forKey: prioritiesKey)
    }



    private static func persistCompleted(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: completedKey)
    }

    // MARK: - Edit

    func updateEvent(
        _ item: TimelineItem,
        title: String,
        location: String?,
        notes: String?,
        start: Date,
        end: Date,
        isAllDay: Bool
    ) async throws {
        guard await calendarService.requestAccess() else {
            throw CalendarEditError.notFound
        }
        try calendarService.updateEvent(
            sourceID: item.sourceID,
            occurrenceStart: item.date,
            title: title,
            location: location,
            notes: notes,
            start: start,
            end: end,
            isAllDay: isAllDay
        )
        await loadEvents()
        contentRevision += 1
        // Keep selection on the (possibly retimed) event.
        let newID = "event:\(item.sourceID)@\(start.timeIntervalSince1970)"
        if events.contains(where: { $0.id == newID }) {
            selection = newID
        } else if let match = events.first(where: { $0.sourceID == item.sourceID }) {
            selection = match.id
        }
    }

    func updateNote(_ item: TimelineItem, title: String, body: String) async throws {
        try await notesService.updateNote(id: item.sourceID, title: title, body: body)
        await loadNotes()
        contentRevision += 1
        if let updated = notes.first(where: { $0.sourceID == item.sourceID }) {
            selection = updated.id
        }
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

    func deleteItem(_ item: TimelineItem) async throws {
        switch item.kind {
        case .event:
            guard await calendarService.requestAccess() else {
                throw CalendarEditError.notFound
            }
            try calendarService.deleteEvent(sourceID: item.sourceID, occurrenceStart: item.date)
            if selection == item.id { selection = nil }
            await loadEvents()
        case .note:
            try await notesService.deleteNote(id: item.sourceID)
            completedNoteIDs.remove(item.sourceID)
            if selection == item.id { selection = nil }
            await loadNotes()
        }
        contentRevision += 1
        itemPendingDelete = nil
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
