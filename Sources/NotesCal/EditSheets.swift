import SwiftUI
import AppKit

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
    @Published var priority: NotePriority
    @Published var status: String?
    @Published var isError = false
    @Published var busy = false
    @Published var loading = true

    let item: TimelineItem

    init(item: TimelineItem) {
        self.item = item
        title = item.title
        body = ""
        priority = .schedule
    }

    func load(using store: Store) async {
        loading = true
        defer { loading = false }
        priority = store.notePriority(for: item)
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
            store.setNotePriority(priority, for: item)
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
                Section("Priority") {
                    Picker("Priority", selection: $model.priority) {
                        ForEach(NotePriority.allCases) { p in
                            HStack {
                                Circle().fill(p.color).frame(width: 8, height: 8)
                                Text(p.title)
                            }
                            .tag(p)
                        }
                    }
                    .pickerStyle(.radioGroup)
                }
                Section {
                    if model.loading {
                        ProgressView()
                    } else {
                        TextEditor(text: $model.body)
                            .font(.body)
                            .frame(minHeight: 200)
                    }
                } header: {
                    Text("Body")
                } footer: {
                    Text("Existing images and attachments are kept when you save. Only the text above is edited.")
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

