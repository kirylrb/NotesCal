import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var focusTimer: FocusTimer

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } content: {
            Group {
                switch store.scope {
                case .timeline: TimelineList()
                case .allNotes: AllNotesList()
                }
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 400)
        } detail: {
            DetailView()
        }
        .searchable(
            text: $store.search,
            prompt: store.scope == .timeline ? "Search events and notes" : "Search notes"
        )
        .toolbar {
            ToolbarItemGroup {
                switch store.scope {
                case .timeline:
                    Picker("Range", selection: $store.range) {
                        ForEach(Store.Range.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                case .allNotes:
                    Picker("Sort", selection: $store.noteSort) {
                        ForEach(Store.NoteSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                }

                // 25-minute focus timer (Pomodoro-style). Click again to cancel.
                Button {
                    focusTimer.toggle()
                } label: {
                    HStack(spacing: 4) {
                        Text("🍅")
                            .font(.body)
                        if focusTimer.isRunning {
                            Text(focusTimer.label)
                                .font(.body.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .help(focusTimer.isRunning
                      ? "Cancel focus timer (\(focusTimer.label) left)"
                      : "Start focus timer")
                .accessibilityLabel(focusTimer.isRunning
                                    ? "Cancel focus timer, \(focusTimer.label) remaining"
                                    : "Start focus timer")

                Menu {
                    Button {
                        store.showingNewEvent = true
                    } label: {
                        Label("New Event", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        store.showingNewNote = true
                    } label: {
                        Label("New Note", systemImage: "note.text.badge.plus")
                    }
                } label: {
                    Label("New", systemImage: "plus")
                }

                Button {
                    Task { await store.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(store.isLoading)
            }
        }
        .sheet(item: $store.eventBeingEdited) { item in
            EditEventSheet(item: item).environmentObject(store)
        }
        .sheet(item: $store.noteBeingEdited) { item in
            EditNoteSheet(item: item).environmentObject(store)
        }
        .sheet(isPresented: $store.showingNewEvent) {
            NewEventSheet().environmentObject(store)
        }
        .sheet(isPresented: $store.showingNewNote) {
            NewNoteSheet().environmentObject(store)
        }
        .confirmationDialog(
            store.itemPendingDelete.map { "Delete “\($0.title)”?" } ?? "Delete?",
            isPresented: Binding(
                get: { store.itemPendingDelete != nil },
                set: { if !$0 { store.itemPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let item = store.itemPendingDelete {
                    Task {
                        do {
                            try await store.deleteItem(item)
                        } catch {
                            if item.kind == .event {
                                store.calendarIssue = error.localizedDescription
                            } else {
                                store.notesIssue = error.localizedDescription
                            }
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                store.itemPendingDelete = nil
            }
        } message: {
            if let item = store.itemPendingDelete {
                Text(item.kind == .event
                     ? "This removes the event from Calendar."
                     : "This deletes the note from Notes.")
            }
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var store: Store

    private var folderBinding: Binding<String?> {
        Binding(
            get: { store.folderSelection },
            set: { if let value = $0 { store.folderSelection = value } }
        )
    }

    var body: some View {
        List(selection: folderBinding) {
            Section("View") {
                Picker("View", selection: $store.scope) {
                    ForEach(Store.Scope.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if store.scope == .timeline {
                Section("Show") {
                    Picker("Show", selection: $store.filter) {
                        ForEach(Store.Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            if let issue = store.calendarIssue {
                IssueView(text: issue, pane: "Privacy_Calendars")
            }
            if let issue = store.notesIssue {
                IssueView(text: issue, pane: "Privacy_Automation")
            }

            Section("Todos") {
                Toggle("Hide completed notes", isOn: $store.hideCompleted)
                if !store.completedNoteIDs.isEmpty {
                    Text("\(store.completedNoteIDs.count) marked done")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if store.scope == .timeline {
                Section("Calendars") {
                    ForEach(store.calendarSources) { SourceToggle(source: $0) }
                }
            }
            switch store.scope {
            case .timeline:
                // Timeline: folders are show/hide filters.
                Section("Note folders") {
                    ForEach(store.noteSources) { SourceToggle(source: $0) }
                }
            case .allNotes:
                // All notes: pick one folder to look at.
                Section("Folders") {
                    Label("All notes", systemImage: "tray.full")
                        .badge(store.notes.filter { !(store.hideCompleted && store.isNoteCompleted($0)) }.count)
                        .tag(allFoldersTag)
                    ForEach(store.noteSources) { source in
                        Label(source.name, systemImage: "folder")
                            .badge(store.notes.filter {
                                $0.container == source.name
                                    && !(store.hideCompleted && store.isNoteCompleted($0))
                            }.count)
                            .tag(source.name)
                    }
                }
            }
        }
        .listStyle(.sidebar)
    }
}

struct SourceToggle: View {
    @EnvironmentObject var store: Store
    let source: SourceInfo

    var body: some View {
        Toggle(isOn: store.visibility(for: source.key)) {
            HStack(spacing: 6) {
                Circle().fill(source.color).frame(width: 9, height: 9)
                Text(source.name).lineLimit(1)
            }
        }
    }
}

struct IssueView: View {
    let text: String
    let pane: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.glass)
        }
        .padding(.vertical, 4)
    }
}

// MARK: - Timeline (dated)

struct TimelineList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        ScrollViewReader { proxy in
            List(selection: $store.selection) {
                ForEach(store.sections) { section in
                    Section {
                        if section.items.isEmpty {
                            Text("Nothing scheduled").foregroundStyle(.secondary)
                        }
                        ForEach(section.items) { item in
                            RowView(item: item).tag(item.id)
                        }
                    } header: {
                        Text(Self.title(for: section.day)).id(section.day)
                    }
                }
            }
            .onChange(of: store.events.count) { scrollToToday(proxy) }
            .onChange(of: store.notes.count) { scrollToToday(proxy) }
            .onChange(of: store.range) { scrollToToday(proxy) }
        }
    }

    private func scrollToToday(_ proxy: ScrollViewProxy) {
        let today = Calendar.current.startOfDay(for: Date())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            proxy.scrollTo(today, anchor: .top)
        }
    }

    static func title(for day: Date) -> String {
        let cal = Calendar.current
        let label = day.formatted(.dateTime.weekday(.wide).month(.abbreviated).day())
        if cal.isDateInToday(day) { return "Today · " + label }
        if cal.isDateInTomorrow(day) { return "Tomorrow · " + label }
        if cal.isDateInYesterday(day) { return "Yesterday · " + label }
        return label
    }
}

// MARK: - All notes (not tied to a day)

struct AllNotesList: View {
    @EnvironmentObject var store: Store

    var body: some View {
        let sections = store.folderSections
        List(selection: $store.selection) {
            ForEach(sections) { section in
                Section {
                    ForEach(section.items) { item in
                        RowView(item: item, showsDate: true).tag(item.id)
                    }
                } header: {
                    Text("\(section.name) · \(section.items.count)")
                }
            }
        }
        .overlay {
            if sections.isEmpty {
                if store.search.isEmpty {
                    ContentUnavailableView(
                        "No notes",
                        systemImage: "note.text",
                        description: Text("Notes from the selected folders will appear here.")
                    )
                } else {
                    ContentUnavailableView.search(text: store.search)
                }
            }
        }
    }
}

struct RowView: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    var showsDate = false

    private var isCompletedNote: Bool {
        item.kind == .note && store.isNoteCompleted(item)
    }

    private var subtitle: String {
        if showsDate {
            return "Edited " + item.date.formatted(.relative(presentation: .named))
        }
        switch item.kind {
        case .event:
            if let loc = item.location, !loc.isEmpty { return "\(item.container) · \(loc)" }
            return item.container
        case .note:
            return "Note · \(item.container)"
        }
    }

    private var trailingLabel: String {
        if showsDate { return item.date.formatted(date: .abbreviated, time: .omitted) }
        if item.kind == .event && item.isAllDay { return "All day" }
        return item.date.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        HStack(spacing: 10) {
            if item.kind == .note {
                Button {
                    store.toggleNoteCompleted(item)
                } label: {
                    Image(systemName: isCompletedNote ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isCompletedNote ? .green : item.color)
                }
                .buttonStyle(.plain)
                .frame(width: 22)
            } else {
                Image(systemName: "calendar")
                    .foregroundStyle(item.color)
                    .frame(width: 22)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .lineLimit(1)
                    .strikethrough(isCompletedNote)
                    .foregroundStyle(isCompletedNote ? .secondary : .primary)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer()
            Text(trailingLabel)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
        }
        .padding(.vertical, 2)
    }
}

// MARK: - Detail

struct DetailView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if let item = store.item(withID: store.selection) {
            switch item.kind {
            case .event:
                EventDetail(item: item)
                    .id("\(item.id)-\(store.contentRevision)")
            case .note:
                NoteDetail(item: item)
                    .id("\(item.id)-\(store.contentRevision)")
            }
        } else {
            ContentUnavailableView(
                "Nothing selected",
                systemImage: "tray",
                description: Text("Select an event or note.")
            )
        }
    }
}

struct RelatedList: View {
    @EnvironmentObject var store: Store
    let title: String
    let items: [TimelineItem]

    var body: some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.headline)
                ForEach(items) { related in
                    Button {
                        store.selection = related.id
                    } label: {
                        RowView(item: related)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

struct EventDetail: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem

    private var whenText: String {
        if item.isAllDay {
            return item.date.formatted(date: .complete, time: .omitted) + " · All day"
        }
        var s = item.date.formatted(date: .complete, time: .shortened)
        if let end = item.endDate {
            s += " – " + end.formatted(date: .omitted, time: .shortened)
        }
        return s
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Circle().fill(item.color).frame(width: 12, height: 12)
                    Text(item.container).foregroundStyle(.secondary)
                }
                Text(item.title).font(.largeTitle.bold())
                Label(whenText, systemImage: "clock")
                if let loc = item.location, !loc.isEmpty {
                    Label(loc, systemImage: "mappin.and.ellipse")
                }
                if let url = item.url {
                    Link(destination: url) {
                        Label(url.absoluteString, systemImage: "link")
                    }
                }
                if let text = item.detailText, !text.isEmpty {
                    Divider()
                    Text(text).textSelection(.enabled)
                }

                Divider()
                RelatedList(title: "Related notes", items: store.relatedNotes(for: item))

                HStack {
                    Button("Edit") { store.eventBeingEdited = item }
                        .buttonStyle(.glass)
                    Button("New note for this event") {
                        Task { await store.createNote(for: item) }
                    }
                    .buttonStyle(.glassProminent)
                    Button("Open in Calendar") { store.openInCalendar(item) }
                        .buttonStyle(.glass)
                    Button("Delete", role: .destructive) {
                        store.itemPendingDelete = item
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct NoteDetail: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    // Avoids @State (a macro that needs the full Xcode toolchain with some SDKs).
    @StateObject private var loader = NoteBodyLoader()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label(item.container, systemImage: "folder").foregroundStyle(.secondary)
                Text(item.title).font(.largeTitle.bold())
                Label(
                    "Edited " + item.date.formatted(date: .abbreviated, time: .shortened),
                    systemImage: "pencil"
                )
                Divider()

                if loader.loaded {
                    ForEach(Array(loader.blocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .text(let text):
                            Text(text)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        case .image(let url):
                            NoteImageThumb(url: url)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else if let failure = loader.failure {
                    Text(failure).foregroundStyle(.secondary)
                } else {
                    ProgressView()
                }

                Divider()
                RelatedList(title: "Related events", items: store.relatedEvents(for: item))

                HStack {
                    Button {
                        store.toggleNoteCompleted(item)
                    } label: {
                        Label(
                            store.isNoteCompleted(item) ? "Mark incomplete" : "Mark done",
                            systemImage: store.isNoteCompleted(item) ? "circle" : "checkmark.circle"
                        )
                    }
                    .buttonStyle(.glass)
                    Button("Edit") { store.noteBeingEdited = item }
                        .buttonStyle(.glass)
                    Button("Open in Notes") { store.openInNotes(item) }
                        .buttonStyle(.glassProminent)
                    Button("Delete", role: .destructive) {
                        store.itemPendingDelete = item
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(item.id)-\(store.contentRevision)") {
            await loader.load(item, using: store)
        }
    }
}

@MainActor
final class NoteBodyLoader: ObservableObject {
    @Published var blocks: [NoteBlock] = []
    @Published var loaded = false
    @Published var failure: String?

    func load(_ note: TimelineItem, using store: Store) async {
        blocks = []
        loaded = false
        failure = nil
        do {
            let ordered = try await store.noteBlocks(for: note)
            if ordered.isEmpty {
                // Fallback to plaintext if HTML parsing yielded nothing.
                let text = try await store.noteBody(for: note)
                blocks = text.isEmpty ? [] : [.text(text)]
            } else {
                blocks = ordered
            }
            loaded = true
        } catch {
            // Password-protected notes can't be read through AppleScript.
            failure = "Couldn't load this note's text (it may be locked). " + error.localizedDescription
        }
    }
}


// MARK: - Edit event (EventKit)

@MainActor
final class EditEventModel: ObservableObject {
    @Published var title: String
    @Published var location: String
    @Published var notes: String
    @Published var start: Date
    @Published var end: Date
    @Published var isAllDay: Bool
    @Published var status: String?
    @Published var isError = false
    @Published var busy = false

    let item: TimelineItem

    init(item: TimelineItem) {
        self.item = item
        title = item.title
        location = item.location ?? ""
        notes = item.detailText ?? ""
        start = item.date
        end = item.endDate ?? item.date.addingTimeInterval(3600)
        isAllDay = item.isAllDay
    }

    func save(using store: Store) async {
        busy = true
        defer { busy = false }
        do {
            try await store.updateEvent(
                item,
                title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "(No title)" : title,
                location: location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : location,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes,
                start: start,
                end: end < start ? start.addingTimeInterval(3600) : end,
                isAllDay: isAllDay
            )
            store.eventBeingEdited = nil
        } catch {
            status = error.localizedDescription
            isError = true
        }
    }
}

struct EditEventSheet: View {
    @EnvironmentObject var store: Store
    @Environment(\.dismiss) private var dismiss
    @StateObject private var model: EditEventModel

    init(item: TimelineItem) {
        _model = StateObject(wrappedValue: EditEventModel(item: item))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Title") {
                    TextField("Title", text: $model.title, axis: .vertical)
                        .font(.title2)
                        .lineLimit(1...3)
                }
                Section("When & where") {
                    TextField("Location", text: $model.location)
                        .font(.body)
                    Toggle("All day", isOn: $model.isAllDay)
                    DatePicker("Starts", selection: $model.start, displayedComponents: model.isAllDay ? [.date] : [.date, .hourAndMinute])
                    DatePicker("Ends", selection: $model.end, displayedComponents: model.isAllDay ? [.date] : [.date, .hourAndMinute])
                }
                Section("Notes") {
                    TextEditor(text: $model.notes)
                        .font(.body)
                        .frame(minHeight: 120)
                }
                if let status = model.status {
                    Section {
                        Text(status).foregroundStyle(model.isError ? .red : .secondary)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { store.eventBeingEdited = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    Task { await model.save(using: store) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.busy)
                .buttonStyle(.glassProminent)
            }
            .padding()
        }
        .frame(minWidth: 420, minHeight: 380)
    }
}

// MARK: - Edit note (Notes AppleScript)

@MainActor
final class EditNoteModel: ObservableObject {
    @Published var title: String
    @Published var body: String
    @Published var status: String?
    @Published var isError = false
    @Published var busy = false
    @Published var loading = true

    let item: TimelineItem

    init(item: TimelineItem) {
        self.item = item
        title = item.title
        body = ""
    }

    func load(using store: Store) async {
        loading = true
        defer { loading = false }
        do {
            body = try await store.noteBody(for: item)
        } catch {
            status = "Could not load note body. " + error.localizedDescription
            isError = true
        }
    }

    func save(using store: Store) async {
        busy = true
        defer { busy = false }
        do {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            try await store.updateNote(item, title: t.isEmpty ? "Untitled note" : t, body: body)
            store.noteBeingEdited = nil
        } catch {
            status = error.localizedDescription
            isError = true
        }
    }
}

struct EditNoteSheet: View {
    @EnvironmentObject var store: Store
    @StateObject private var model: EditNoteModel

    init(item: TimelineItem) {
        _model = StateObject(wrappedValue: EditNoteModel(item: item))
    }

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Title") {
                    TextField("Title", text: $model.title, axis: .vertical)
                        .font(.title2)
                        .lineLimit(1...3)
                }
                Section("Body") {
                    if model.loading {
                        ProgressView()
                    } else {
                        TextEditor(text: $model.body)
                            .font(.body)
                            .frame(minHeight: 200)
                    }
                }
                if let status = model.status {
                    Section {
                        Text(status).foregroundStyle(model.isError ? .red : .secondary)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { store.noteBeingEdited = nil }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Save") {
                    Task { await model.save(using: store) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.busy || model.loading)
                .buttonStyle(.glassProminent)
            }
            .padding()
        }
        .frame(minWidth: 420, minHeight: 420)
        .task { await model.load(using: store) }
    }
}


// MARK: - New event

@MainActor
final class NewEventModel: ObservableObject {
    @Published var title = ""
    @Published var location = ""
    @Published var notes = ""
    @Published var start: Date = Date()
    @Published var end: Date = Date().addingTimeInterval(3600)
    @Published var isAllDay = false
    @Published var calendarIdentifier: String = ""
    @Published var status: String?
    @Published var isError = false
    @Published var busy = false

    func prepare(using store: Store) {
        if calendarIdentifier.isEmpty {
            calendarIdentifier = store.defaultCalendarIdentifier ?? store.writableCalendarOptions.first?.identifier ?? ""
        }
        // Snap start to next half hour
        let cal = Calendar.current
        var comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: Date())
        let minute = comps.minute ?? 0
        comps.minute = minute < 30 ? 30 : 0
        if minute >= 30 { comps.hour = (comps.hour ?? 0) + 1 }
        start = cal.date(from: comps) ?? Date()
        end = start.addingTimeInterval(3600)
    }

    func save(using store: Store) async {
        busy = true
        defer { busy = false }
        do {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            try await store.createEvent(
                title: t.isEmpty ? "(No title)" : t,
                location: location.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : location,
                notes: notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : notes,
                start: start,
                end: end < start ? start.addingTimeInterval(3600) : end,
                isAllDay: isAllDay,
                calendarIdentifier: calendarIdentifier.isEmpty ? nil : calendarIdentifier
            )
        } catch {
            status = error.localizedDescription
            isError = true
        }
    }
}

struct NewEventSheet: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = NewEventModel()

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Title") {
                    TextField("Title", text: $model.title, axis: .vertical)
                        .font(.title2)
                        .lineLimit(1...3)
                }
                Section("When & where") {
                    if !store.writableCalendarOptions.isEmpty {
                        Picker("Calendar", selection: $model.calendarIdentifier) {
                            ForEach(store.writableCalendarOptions, id: \.identifier) { cal in
                                Text(cal.title).tag(cal.identifier)
                            }
                        }
                    }
                    TextField("Location", text: $model.location)
                        .font(.body)
                    Toggle("All day", isOn: $model.isAllDay)
                    DatePicker("Starts", selection: $model.start, displayedComponents: model.isAllDay ? [.date] : [.date, .hourAndMinute])
                    DatePicker("Ends", selection: $model.end, displayedComponents: model.isAllDay ? [.date] : [.date, .hourAndMinute])
                }
                Section("Notes") {
                    TextEditor(text: $model.notes)
                        .font(.body)
                        .frame(minHeight: 100)
                }
                if let status = model.status {
                    Section {
                        Text(status).foregroundStyle(model.isError ? .red : .secondary)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { store.showingNewEvent = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create") {
                    Task { await model.save(using: store) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.busy)
                .buttonStyle(.glassProminent)
            }
            .padding()
        }
        .frame(minWidth: 440, minHeight: 420)
        .onAppear { model.prepare(using: store) }
    }
}

// MARK: - New note

@MainActor
final class NewNoteModel: ObservableObject {
    @Published var title = ""
    @Published var body = ""
    @Published var status: String?
    @Published var isError = false
    @Published var busy = false

    func save(using store: Store) async {
        busy = true
        defer { busy = false }
        do {
            let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
            try await store.createBlankNote(
                title: t.isEmpty ? "Untitled note" : t,
                body: body
            )
        } catch {
            status = error.localizedDescription
            isError = true
        }
    }
}

struct NewNoteSheet: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = NewNoteModel()

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Title") {
                    TextField("Title", text: $model.title, axis: .vertical)
                        .font(.title2)
                        .lineLimit(1...3)
                }
                Section("Body") {
                    TextEditor(text: $model.body)
                        .font(.body)
                        .frame(minHeight: 200)
                }
                if let status = model.status {
                    Section {
                        Text(status).foregroundStyle(model.isError ? .red : .secondary)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel") { store.showingNewNote = false }
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create") {
                    Task { await model.save(using: store) }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(model.busy)
                .buttonStyle(.glassProminent)
            }
            .padding()
        }
        .frame(minWidth: 440, minHeight: 420)
    }
}

// MARK: - Settings (Focus timer)

struct FocusTimerSettingsView: View {
    @EnvironmentObject var focusTimer: FocusTimer

    var body: some View {
        Form {
            Section {
                Picker("Duration", selection: $focusTimer.durationMinutes) {
                    ForEach(FocusTimer.durationOptions, id: \.self) { minutes in
                        Text(minutes == 1 ? "1 minute" : "\(minutes) minutes")
                            .tag(minutes)
                    }
                }
                .pickerStyle(.menu)

                Picker("Notification sound", selection: $focusTimer.notificationSoundID) {
                    Text("Default").tag(FocusTimer.defaultSoundID)
                    ForEach(FocusTimer.systemSoundNames, id: \.self) { name in
                        Text(name).tag(name)
                    }
                }
                .pickerStyle(.menu)

                Picker("Repeat sound", selection: $focusTimer.soundRepeatCount) {
                    ForEach(FocusTimer.repeatOptions, id: \.self) { n in
                        Text(n == 1 ? "Once" : "\(n) times")
                            .tag(n)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Focus timer")
            } footer: {
                Text("Changing the sound plays a preview. When the timer ends, the sound repeats the chosen number of times (local playback and staggered notifications).")
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 380, minHeight: 220)
        .padding()
    }
}

// MARK: - Note attachment image

struct NoteImageThumb: View {
    let url: URL
    // Avoids @State macro issues on some toolchains.
    @StateObject private var model = NoteImageModel()

    var body: some View {
        Group {
            if let image = model.image {
                Image(nsImage: image)
                    .resizable()
                    .aspectRatio(contentMode: .fit)
                    .frame(maxWidth: 480, maxHeight: 360, alignment: .leading)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .strokeBorder(.quaternary, lineWidth: 1)
                    )
                    .onTapGesture {
                        NSWorkspace.shared.open(url)
                    }
                    .help("Open image")
            } else if model.failed {
                Image(systemName: "photo")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 200, minHeight: 80)
            } else {
                ProgressView()
                    .frame(maxWidth: 200, minHeight: 80)
            }
        }
        .task(id: url) {
            await model.load(url)
        }
    }
}

@MainActor
final class NoteImageModel: ObservableObject {
    @Published var image: NSImage?
    @Published var failed = false

    func load(_ url: URL) async {
        image = nil
        failed = false
        let path = url.path
        let img = await Task.detached(priority: .userInitiated) {
            NSImage(contentsOfFile: path)
        }.value
        if let img {
            image = img
        } else {
            failed = true
        }
    }
}
