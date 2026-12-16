import SwiftUI
import AppKit
import EventKit
import os

/// Drag-and-drop trace: the unified log (subsystem com.example.NotesCal,
/// category drag) and, in UI-test mode, stderr, so the UI test output shows
/// how far a drag got.
enum DragTrace {
    private static let logger = Logger(subsystem: "com.example.NotesCal", category: "drag")

    static func note(_ message: String) {
        logger.notice("\(message, privacy: .public)")
        if Store.isUITest {
            FileHandle.standardError.write(Data("[NotesCal] \(message)\n".utf8))
        }
    }
}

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

    /// How often NotesCal reads the notes list from Notes again. Calendar and
    /// Reminders need no polling: EventKit says when they change.
    enum UpdateInterval: Int, CaseIterable, Identifiable {
        case manual = 0
        case oneMinute = 1
        case fiveMinutes = 5
        case fifteenMinutes = 15
        case thirtyMinutes = 30
        case hour = 60
        var id: Int { rawValue }

        var title: String {
            switch self {
            case .manual: return "Manually"
            case .oneMinute: return "Every minute"
            case .hour: return "Every hour"
            default: return "Every \(rawValue) minutes"
            }
        }

        var seconds: Double? { self == .manual ? nil : Double(rawValue * 60) }
    }

    // Everything the timeline is built from calls `timelineChanged()` when it
    // changes, so `sections` is rebuilt only then and not on every redraw.
    @Published var events: [TimelineItem] = [] {
        didSet { timelineChanged(); scheduleClockTick() }
    }
    @Published var notes: [TimelineItem] = [] {
        didSet { timelineChanged() }
    }
    @Published var reminders: [TimelineItem] = [] {
        didSet { timelineChanged() }
    }
    /// Notes smart folder name → ids of the notes it currently shows.
    @Published var smartFolders: [String: Set<String>] = [:] {
        didSet { timelineChanged() }
    }
    @Published var calendarSources: [SourceInfo] = []
    @Published var reminderSources: [SourceInfo] = []
    @Published var selection: String?
    @Published var search = "" {
        didSet { timelineChanged() }
    }
    /// Timeline date range; remembered between launches.
    @Published var range: Range = Store.defaults.string(forKey: Keys.range)
        .flatMap(Range.init(rawValue:)) ?? .month {
        didSet {
            guard oldValue != range else { return }
            Store.defaults.set(range.rawValue, forKey: Keys.range)
            timelineChanged()
            Task { await loadEvents() }
        }
    }
    /// Keys like "cal:Work" / "rem:Groceries" / "folder:Notes" that the user
    /// switched off, kept between launches.
    @Published var hidden = Set(Store.defaults.value(forKey: Keys.hidden, default: [String]())) {
        didSet { Store.defaults.set(hidden.sorted(), forKey: Keys.hidden); timelineChanged() }
    }
    @Published var calendarIssue: String?
    @Published var notesIssue: String?
    @Published var remindersIssue: String?
    @Published var isLoading = false
    /// Note sourceIDs the user marked done (local todo state, not in Notes.app).
    @Published var completedNoteIDs = Set(Store.defaults.value(forKey: Keys.completed, default: [String]())) {
        didSet { Store.defaults.set(Array(completedNoteIDs), forKey: Keys.completed); timelineChanged() }
    }
    /// Note sourceID → priority raw value (local; not written into Notes.app).
    @Published var notePriorities = Store.defaults.value(forKey: Keys.priorities, default: [String: Int]()) {
        didSet { Store.defaults.set(notePriorities, forKey: Keys.priorities); timelineChanged() }
    }
    /// Sidebar "Show → Completed" switch (inverted): hides every done item,
    /// see `isDone`. Checked-off reminders aren't even fetched while it's on.
    @Published var hideCompleted = Store.defaults.value(forKey: Keys.hideCompleted, default: true) {
        didSet {
            guard oldValue != hideCompleted else { return }
            Store.defaults.set(hideCompleted, forKey: Keys.hideCompleted)
            timelineChanged()
            Task { await loadReminders() }
        }
    }
    /// Timeline only: hide all notes from the day list.
    @Published var hideNotesInTimeline = Store.defaults.value(forKey: Keys.hideNotesInTimeline, default: false) {
        didSet { Store.defaults.set(hideNotesInTimeline, forKey: Keys.hideNotesInTimeline); timelineChanged() }
    }
    /// Settings → Check Notes for changes.
    @Published var updateInterval = UpdateInterval(
        rawValue: Store.defaults.value(forKey: Keys.updateInterval, default: UpdateInterval.fiveMinutes.rawValue)
    ) ?? .fiveMinutes {
        didSet {
            guard oldValue != updateInterval else { return }
            Store.defaults.set(updateInterval.rawValue, forKey: Keys.updateInterval)
            startPolling()
        }
    }
    /// The time the timeline was last built for. It moves on only when
    /// something on screen changes with time (an event ends, a new day starts),
    /// see `scheduleClockTick`, instead of on a fixed timer.
    @Published private(set) var now = Date() {
        didSet { timelineChanged() }
    }
    /// Note sourceID → date (seconds since 1970) the user dragged the note to.
    /// Notes.app's modification date is read-only, so this lives in NotesCal only.
    @Published var noteDateOverrides = Store.defaults.value(forKey: Keys.dateOverrides, default: [String: Double]()) {
        didSet { Store.defaults.set(noteDateOverrides, forKey: Keys.dateOverrides) }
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
    @Published var itemPendingDelete: TimelineItem?
    /// Bumped after an edit so detail views reload body/title without re-selecting.
    @Published var contentRevision: Int = 0

    /// UI-test mode (NOTESCAL_UI_TEST=1, set by UITests/run-ui-tests.sh): fixed
    /// fixture notes, no Calendar/Notes/Reminders access, and settings kept in a
    /// throwaway defaults domain so the user's own settings are never touched.
    nonisolated static let isUITest = ProcessInfo.processInfo.environment["NOTESCAL_UI_TEST"] == "1"
    static let defaults: UserDefaults = {
        guard isUITest else { return .standard }
        let suite = "NotesCal.UITests"
        UserDefaults().removePersistentDomain(forName: suite)
        return UserDefaults(suiteName: suite)!
    }()

    private let calendarService = CalendarService()
    private let notesService = NotesService()
    private var observers: [NSObjectProtocol] = []
    private var priorityCalendarsReady = false

    // MARK: Update state

    /// Built timeline and sidebar folder list; nil once an input changed.
    private var sectionsCache: [DaySection]?
    private var noteSourcesCache: [SourceInfo]?
    /// Whether any NotesCal window shows on screen. While none does, changes
    /// are only noted (`eventsStale`, `notesStale`) and read on return.
    private var isVisible = true
    private var eventsStale = false
    private var notesStale = false
    private var isFetchingNotes = false
    /// The last list read from Notes, to skip redrawing and re-saving the same list.
    private var lastNotesSnapshot: NotesSnapshot?
    private var eventsReloadTask: Task<Void, Never>?
    private var pollTask: Task<Void, Never>?
    private var clockTask: Task<Void, Never>?

    /// UserDefaults keys of the settings and local data kept between launches.
    private enum Keys {
        static let range = "NotesCal.range"
        static let completed = "NotesCal.completedNoteIDs"
        static let hidden = "NotesCal.hiddenSources"
        static let hideCompleted = "NotesCal.hideCompleted"
        static let hideNotesInTimeline = "NotesCal.hideNotesInTimeline"
        static let priorities = "NotesCal.notePriorities"
        static let dateOverrides = "NotesCal.noteDateOverrides"
        static let noteEvents = "NotesCal.noteEventIDs"
        static let eventNotes = "NotesCal.eventNoteIDs"
        static let noteSchedules = "NotesCal.noteSchedules"
        static let notesCache = "NotesCal.notesCache"
        static let updateInterval = "NotesCal.updateInterval"
    }

    /// Note sourceID → identifier of the event it was turned into, so changing
    /// the priority again moves that event instead of making another one.
    private var noteEventIDs = Store.defaults.value(forKey: Keys.noteEvents, default: [String: String]()) {
        didSet { Store.defaults.set(noteEventIDs, forKey: Keys.noteEvents) }
    }

    /// Event sourceID → id of the note made for it with "New note for this
    /// event", so converting the event folds that note in instead of leaving it.
    private var eventNoteIDs = Store.defaults.value(forKey: Keys.eventNotes, default: [String: String]()) {
        didSet { Store.defaults.set(eventNoteIDs, forKey: Keys.eventNotes) }
    }

    /// Note sourceID → time and options of the event or reminder it was
    /// converted from (Notes can't store them), used when converting it back.
    private var noteSchedules = Store.defaults.decoded([String: NoteSchedule].self, forKey: Keys.noteSchedules) ?? [:] {
        didSet { Store.defaults.setEncoded(noteSchedules, forKey: Keys.noteSchedules) }
    }

    init() {
        guard !Self.isUITest else { return }
        let center = NotificationCenter.default
        // Calendar or Reminders changed anywhere on the system.
        observers.append(center.addObserver(forName: .EKEventStoreChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.eventStoreChanged() }
        })
        // Shown, hidden, minimized, covered, screen locked or asleep.
        observers.append(center.addObserver(
            forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.visibilityChanged(NSApp.occlusionState.contains(.visible))
            }
        })
        // Midnight, or the clock or time zone was changed.
        observers.append(center.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.clockTicked() }
        })
        startPolling()
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
        eventsReloadTask?.cancel()
        pollTask?.cancel()
        clockTask?.cancel()
    }

    // MARK: - Keeping up to date

    private func timelineChanged() {
        sectionsCache = nil
        noteSourcesCache = nil
    }

    /// Assigns only a different value: setting a @Published property redraws
    /// every view that reads the store, even when the value is the same.
    private func update<T: Equatable>(_ keyPath: ReferenceWritableKeyPath<Store, T>, to value: T) {
        if self[keyPath: keyPath] != value { self[keyPath: keyPath] = value }
    }

    /// EventKit sends several notifications for one change (and one for each
    /// of our own saves), so wait for them to settle and reload once.
    private func eventStoreChanged() {
        guard isVisible else {
            eventsStale = true
            return
        }
        eventsReloadTask?.cancel()
        eventsReloadTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await self?.loadEvents()
        }
    }

    private func visibilityChanged(_ visible: Bool) {
        isVisible = visible
        guard visible else { return }
        if eventsStale {
            eventsStale = false
            Task { await loadEvents() }
        }
        if notesStale {
            notesStale = false
            Task { await loadNotes() }
        }
    }

    /// Reads Notes again every `updateInterval` while a window is on screen;
    /// a check that falls while it's hidden is made when it shows again.
    private func startPolling() {
        pollTask?.cancel()
        guard !Self.isUITest, let seconds = updateInterval.seconds else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                // The tolerance lets macOS wake for this together with other timers.
                try? await Task.sleep(for: .seconds(seconds), tolerance: .seconds(seconds / 10))
                guard !Task.isCancelled, let self else { return }
                if !self.isVisible {
                    self.notesStale = true
                } else if !self.isFetchingNotes {
                    await self.loadNotes()
                }
            }
        }
    }

    /// Wakes once, when the next event on screen ends or the day changes,
    /// rather than every minute.
    private func scheduleClockTick() {
        clockTask?.cancel()
        let next = TimelineLogic.nextClockChange(
            after: Date(), endDates: events.map { $0.endDate ?? $0.date }, calendar: .current
        )
        clockTask = Task { [weak self] in
            let wait = max(1, next.timeIntervalSinceNow)
            try? await Task.sleep(for: .seconds(wait), tolerance: .seconds(min(30, wait / 20)))
            guard !Task.isCancelled else { return }
            self?.clockTicked()
        }
    }

    private func clockTicked() {
        let date = Date()
        let newDay = !Calendar.current.isDate(now, inSameDayAs: date)
        now = date
        if newDay {
            // The date window moved with the day.
            Task { await loadEvents() }
        } else {
            scheduleClockTick()
        }
    }

    // MARK: - Loading

    var window: (start: Date, end: Date) {
        TimelineLogic.window(for: range, today: now, calendar: .current)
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

    /// Asks for Calendar access; when it's off, says so in the sidebar.
    private func hasCalendarAccess() async -> Bool {
        guard await calendarService.requestAccess() else {
            calendarIssue = "Calendar access is off. Allow NotesCal under Privacy & Security → Calendars."
            return false
        }
        return true
    }

    /// Asks for Reminders access; when it's off, says so in the sidebar.
    private func hasReminderAccess() async -> Bool {
        guard await calendarService.requestReminderAccess() else {
            remindersIssue = "Reminders access is off. Allow NotesCal under Privacy & Security → Reminders."
            return false
        }
        return true
    }

    /// Shows an error in the sidebar next to the app it concerns.
    private func report(_ message: String, for kind: ItemKind) {
        switch kind {
        case .event: calendarIssue = message
        case .reminder: remindersIssue = message
        case .note: notesIssue = message
        }
    }

    /// Runs a change to Calendar, Reminders or Notes, then reloads that kind
    /// and refreshes the detail view; a failure is shown in the sidebar.
    private func applyChange(to kind: ItemKind, _ change: () async throws -> Void) async {
        do {
            try await change()
            await reload(kind)
            contentRevision += 1
        } catch {
            report(error.localizedDescription, for: kind)
        }
    }

    /// Selects the item with `id`; failing that (it moved, or lies outside the
    /// date range), the first item from `sourceID`. Otherwise keeps `id` (or,
    /// with no id, the current selection).
    private func select(_ id: String?, sourceID: String? = nil) {
        let all = events + reminders + notes
        selection = all.first { $0.id == id }?.id
            ?? sourceID.flatMap { s in all.first { $0.sourceID == s }?.id }
            ?? id ?? selection
    }

    /// Reloads the items of one kind (events also reload reminders).
    private func reload(_ kind: ItemKind) async {
        switch kind {
        case .event: await loadEvents()
        case .reminder: await loadReminders()
        case .note: await loadNotes()
        }
    }

    func loadEvents() async {
        guard !Self.isUITest else { return }
        guard await hasCalendarAccess() else {
            events = []
            return
        }
        update(\.calendarIssue, to: nil)
        if !priorityCalendarsReady {
            priorityCalendarsReady = true
            do {
                for p in NotePriority.allCases { _ = try priorityCalendarID(p) }
            } catch {
                calendarIssue = "Couldn't create the priority calendars: " + error.localizedDescription
            }
        }
        update(\.calendarSources, to: calendarService.sources())
        now = Date()
        let w = window
        update(\.events, to: calendarService.events(from: w.start, to: w.end))
        await loadReminders()
    }

    /// Called from loadEvents: EventKit's change notification and the date
    /// range cover both calendars and reminders.
    func loadReminders() async {
        guard !Self.isUITest else { return }
        guard await hasReminderAccess() else {
            update(\.reminders, to: [])
            update(\.reminderSources, to: [])
            return
        }
        update(\.remindersIssue, to: nil)
        update(\.reminderSources, to: calendarService.reminderSources())
        let w = window
        update(\.reminders, to: await calendarService.reminders(
            from: w.start, to: w.end, includeCompleted: !hideCompleted
        ))
    }

    /// Reads the notes list from Notes. At launch the list saved last time is
    /// shown first, so notes appear before Notes answers. An unchanged list is
    /// neither redrawn nor saved again.
    func loadNotes() async {
        guard !Self.isUITest else { return }
        if notes.isEmpty, let cached = Store.defaults.decoded(NotesSnapshot.self, forKey: Keys.notesCache) {
            show(cached)
        }
        isFetchingNotes = true
        defer { isFetchingNotes = false }
        do {
            let snapshot = try await notesService.fetchNotes()
            notesStale = false
            update(\.notesIssue, to: nil)
            guard snapshot != lastNotesSnapshot else { return }
            show(snapshot)
            Store.defaults.setEncoded(snapshot, forKey: Keys.notesCache)
        } catch {
            update(\.notesIssue, to: error.localizedDescription)
        }
    }

    private func show(_ snapshot: NotesSnapshot) {
        lastNotesSnapshot = snapshot
        update(\.notes, to: snapshot.notes.map(applyingDateOverride))
        update(\.smartFolders, to: snapshot.smartFolders)
    }

    // MARK: - Unified timeline

    /// Notes folders and smart folders together, by name (smart ones get a gear).
    var noteSources: [SourceInfo] {
        if let cached = noteSourcesCache { return cached }
        let sources = buildNoteSources()
        noteSourcesCache = sources
        return sources
    }

    private func buildNoteSources() -> [SourceInfo] {
        let folders = Set(notes.map(\.container)).map {
            SourceInfo(key: "folder:" + $0, name: $0, color: .notesFolder)
        }
        let smart = smartFolders.keys.map {
            SourceInfo(key: "smart:" + $0, name: $0, color: .notesFolder, isSmartFolder: true)
        }
        return (folders + smart).sorted(byName: \.name)
    }

    func visibility(for key: String) -> Binding<Bool> {
        Binding(
            get: { !self.hidden.contains(key) },
            set: { on in
                if on { self.hidden.remove(key) } else { self.hidden.insert(key) }
            }
        )
    }

    private static func matches(_ item: TimelineItem, query q: String) -> Bool {
        [item.title, item.container, item.location ?? "", item.detailText ?? ""]
            .contains { $0.localizedCaseInsensitiveContains(q) }
    }

    /// Events in the current range from calendars that are switched on.
    private var visibleEvents: [TimelineItem] {
        events.filter { event in
            !hidden.contains("cal:" + event.container) && !(hideCompleted && isDone(event, at: now))
        }
    }

    /// Notes in the date window that pass the folder, priority and done filters.
    private var visibleNotes: [TimelineItem] {
        if hideNotesInTimeline { return [] }
        let w = window
        // Notes shown by smart folders that are switched off, worked out once
        // rather than for every note.
        let hiddenBySmartFolders = smartFolders
            .filter { hidden.contains("smart:" + $0.key) }
            .reduce(into: Set<String>()) { $0.formUnion($1.value) }
        return notes.filter { note in
            guard note.date >= w.start && note.date < w.end else { return false }
            if hidden.contains("folder:" + note.container) { return false }
            if hiddenBySmartFolders.contains(note.sourceID) { return false }
            // A priority calendar switched off also hides notes with that priority.
            if hidden.contains("cal:" + notePriority(for: note).title) { return false }
            if hideCompleted && isDone(note) { return false }
            return true
        }
    }

    /// Reminders from lists that are switched on, without done ones when those are hidden.
    private var visibleReminders: [TimelineItem] {
        reminders.filter { reminder in
            !hidden.contains("rem:" + reminder.container) && !(hideCompleted && isDone(reminder))
        }
    }

    /// Events, reminders and notes shown in the Timeline, after search.
    private var mixedVisibleItems: [TimelineItem] {
        let items = visibleEvents + visibleReminders + visibleNotes
        let q = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return q.isEmpty ? items : items.filter { Self.matches($0, query: q) }
    }

    /// Day-grouped list for Timeline, built again only after something it
    /// depends on changed (see `timelineChanged`).
    var sections: [DaySection] {
        if let cached = sectionsCache { return cached }
        let built = TimelineLogic.daySections(
            mixedVisibleItems,
            window: window,
            today: now,
            includeEmptyToday: search.isEmpty,
            calendar: .current,
            priority: notePriority(for:)
        )
        sectionsCache = built
        return built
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

    /// A note for an event (When/Where/Calendar lines, then room to type),
    /// linked to it so converting the event later folds the note in.
    func createNote(for event: TimelineItem) async {
        let title = Self.eventNoteTitle(for: event)
        let header = ItemConversion.noteHeader(for: ConvertedContent(
            title: event.title, start: event.date, end: event.endDate, isAllDay: event.isAllDay,
            location: event.location, url: event.url, containerName: event.container, sourceKind: .event
        ))
        do {
            let id = try await notesService.createNote(title: title, lines: header)
            guard !id.isEmpty else { return }
            eventNoteIDs[event.sourceID] = id
            let item = TimelineItem(
                id: TimelineItem.noteID(id), kind: .note, sourceID: id,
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
                guard await hasCalendarAccess() else { return }
                // No calendar named like the source: the priority calendar
                // for its priority (Schedule when it has none), not whichever
                // calendar is the system default.
                let priority = ItemConversion.notePriority(forReminderPriority: content.reminderPriority)
                newID = try calendarService.createEvent(
                    from: content, fallbackIdentifier: try? priorityCalendarID(priority)
                ).id
            case .reminder:
                guard await hasReminderAccess() else { return }
                newID = TimelineItem.reminderID(try calendarService.createReminder(from: content))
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
            await reload(target)
            contentRevision += 1
            select(newID)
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

    private func convertedContent(of item: TimelineItem) async throws -> ConvertedContent {
        switch item.kind {
        case .event:
            guard await hasCalendarAccess() else { throw CalendarEditError.notFound }
            return try calendarService.content(ofEvent: item.sourceID, occurrenceStart: item.date)
        case .reminder:
            guard await hasReminderAccess() else { throw CalendarEditError.reminderNotFound }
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
        return TimelineItem.noteID(id)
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

    /// An event's priority: the priority calendar it's in, if any.
    func eventPriority(for item: TimelineItem) -> NotePriority? {
        guard item.kind == .event else { return nil }
        return NotePriority.allCases.first { $0.title == item.container }
    }

    /// Gives a note or an event a priority; reminders have none here.
    func setPriority(_ priority: NotePriority, for item: TimelineItem) {
        switch item.kind {
        case .note: setNotePriority(priority, for: item)
        case .event: Task { await moveEvent(item, toPriority: priority) }
        case .reminder: break
        }
    }

    /// Sets a note's priority and immediately puts it on the calendar named
    /// after that priority (see `convertToEvent`).
    private func setNotePriority(_ priority: NotePriority, for item: TimelineItem) {
        storePriority(priority, for: item)
        Task { await convertToEvent(item) }
    }

    /// Moves an event (a repeating one with all its occurrences) to the
    /// calendar named after the priority.
    private func moveEvent(_ event: TimelineItem, toPriority p: NotePriority) async {
        guard await hasCalendarAccess() else { return }
        await applyChange(to: .event) {
            guard try calendarService.moveEvent(identifier: event.sourceID, toCalendar: priorityCalendarID(p)) else {
                throw CalendarEditError.notFound
            }
        }
        select(event.id, sourceID: event.sourceID)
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

    // MARK: - Priority filter and note → event conversion

    private func priorityCalendarID(_ p: NotePriority) throws -> String {
        try calendarService.calendarIdentifier(named: p.title, color: NSColor(p.color).cgColor)
    }

    /// Puts a note on the calendar named after its priority: moves the event made
    /// from it earlier, or creates an all-day event on the note's Timeline day
    /// (with the note's text). Then marks the note done.
    func convertToEvent(_ note: TimelineItem) async {
        guard note.kind == .note, await hasCalendarAccess() else { return }
        let p = notePriority(for: note)
        do {
            let calendarID = try priorityCalendarID(p)
            var eventID = noteEventIDs[note.sourceID]
            if let existing = eventID,
               try !calendarService.moveEvent(identifier: existing, toCalendar: calendarID) {
                eventID = nil   // deleted in Calendar since; make a new one
            }
            if eventID == nil {
                let created = try calendarService.createEvent(
                    from: ConvertedContent(
                        title: note.title,
                        notes: (try? await noteBody(for: note))?.nilIfBlank,
                        start: Calendar.current.startOfDay(for: note.date),
                        isAllDay: true,
                        containerName: p.title,
                        sourceKind: .note
                    ),
                    calendarIdentifier: calendarID
                )
                eventID = created.sourceID
                noteEventIDs[note.sourceID] = created.sourceID
            }
            setNoteCompleted(note, completed: true)
            let wasSelected = selection == note.id
            await loadEvents()
            contentRevision += 1
            if wasSelected, let eventID { select(nil, sourceID: eventID) }
        } catch {
            calendarIssue = error.localizedDescription
        }
    }

    /// Notes dropped on a sidebar priority calendar become events in that
    /// priority's calendar; events dropped there move to it.
    func handlePriorityDrop(_ payloads: [String], onto p: NotePriority) -> Bool {
        dropTargetPriority = nil
        let items = payloads
            .compactMap { TimelineLogic.itemID(fromDragPayload: $0).flatMap(item(withID:)) }
            .filter { $0.kind != .reminder }
        guard !items.isEmpty else { return false }
        for item in items { setPriority(p, for: item) }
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
    /// move to that day; a priority calendar dropped on a note or event row
    /// sets its priority. Returns false for foreign drags.
    func handleDrop(_ payloads: [String], onto day: Date, row: TimelineItem? = nil) -> Bool {
        dropTargetCounts = [:]
        dropTargetDay = nil
        if let priority = payloads.lazy.compactMap(TimelineLogic.priority(fromDragPayload:)).first {
            guard let row, row.kind != .reminder else { return false }
            setPriority(priority, for: row)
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
        DragTrace.note("move \(item.kind.rawValue) from \(item.date.formatted()) to day \(day.formatted(date: .abbreviated, time: .omitted)): \(days) days")
        guard days != 0 else { return }

        switch item.kind {
        case .event:
            guard await hasCalendarAccess() else { return }
            let wasSelected = selection == item.id
            var start = item.date
            await applyChange(to: .event) {
                start = try self.calendarService.moveEvent(
                    sourceID: item.sourceID, occurrenceStart: item.date, byDays: days
                )
            }
            // An occurrence's id includes its start, so follow it to the new one.
            if wasSelected { select(TimelineItem.eventID(item.sourceID, start: start)) }
        case .reminder:
            if TimelineLogic.isMoveIntoPast(item.date, isAllDay: item.isAllDay, toDay: day, now: Date(), calendar: cal) {
                return
            }
            guard await hasReminderAccess() else { return }
            await applyChange(to: .reminder) {
                try self.calendarService.moveReminder(id: item.sourceID, byDays: days)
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

    /// New Event: an hour-long "New Event" from the next half hour in the
    /// Schedule calendar (the default priority), opened in Calendar to fill in
    /// there (EventKit can't open Calendar's own new-event editor).
    func newEventInCalendar() {
        Task {
            var created: TimelineItem?
            await applyChange(to: .event) {
                guard await hasCalendarAccess() else { throw CalendarEditError.noCalendar }
                let start = ItemConversion.nextHalfHour(after: Date())
                let event = try calendarService.createEvent(
                    from: ConvertedContent(
                        title: "New Event", start: start, end: nil, isAllDay: false,
                        containerName: "", sourceKind: .event
                    ),
                    fallbackIdentifier: try? priorityCalendarID(.schedule)
                )
                openInCalendar(event)
                created = event
            }
            if let created { select(created.id, sourceID: created.sourceID) }
        }
    }

    /// New Reminder: "New Reminder" due today in the default list, opened in
    /// Reminders to fill in there. It gets a due date so the timeline shows it.
    func newReminderInReminders() {
        Task {
            var sourceID: String?
            await applyChange(to: .reminder) {
                guard await hasReminderAccess() else { throw CalendarEditError.noReminderList }
                let id = try calendarService.createReminder(from: ConvertedContent(
                    title: "New Reminder", start: Date(), end: nil, isAllDay: true,
                    containerName: "", sourceKind: .reminder
                ))
                openInReminders(sourceID: id)
                sourceID = id
            }
            if let sourceID { select(TimelineItem.reminderID(sourceID), sourceID: sourceID) }
        }
    }

    /// New Note: an empty note shown in Notes, like Notes' own New Note.
    func newNoteInNotes() {
        Task {
            var id = ""
            await applyChange(to: .note) {
                id = try await notesService.createAndShowEmptyNote()
            }
            if !id.isEmpty { select(TimelineItem.noteID(id), sourceID: id) }
        }
    }

    /// Notes marked done, checked-off reminders, and events that have ended.
    func isDone(_ item: TimelineItem, at date: Date = Date()) -> Bool {
        switch item.kind {
        case .note: return isNoteCompleted(item)
        case .event: return item.hasEnded(at: date)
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
                report(error.localizedDescription, for: item.kind)
            }
        }
    }

    func deleteItem(_ item: TimelineItem) async throws {
        switch item.kind {
        case .event:
            guard await hasCalendarAccess() else { throw CalendarEditError.notFound }
            try calendarService.deleteEvent(sourceID: item.sourceID, occurrenceStart: item.date)
        case .reminder:
            try calendarService.deleteReminder(id: item.sourceID)
        case .note:
            try await notesService.deleteNote(id: item.sourceID)
            // Local state NotesCal kept for the note.
            completedNoteIDs.remove(item.sourceID)
            noteEventIDs.removeValue(forKey: item.sourceID)
            noteSchedules.removeValue(forKey: item.sourceID)
            noteDateOverrides.removeValue(forKey: item.sourceID)
        }
        if selection == item.id { selection = nil }
        await reload(item.kind)
        contentRevision += 1
        itemPendingDelete = nil
    }

    /// Best effort: Reminders' URL scheme; falls back to just opening the app.
    func openInReminders(sourceID: String) {
        if let url = URL(string: "x-apple-reminderkit://REMCDReminder/\(sourceID)"),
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
