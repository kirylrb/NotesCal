import SwiftUI
import AppKit

// MARK: - Shared

/// Title, busy and error state shared by the New Event and New Note sheets.
@MainActor
class NewItemModel: ObservableObject {
    @Published var title = ""
    /// Why the last Create failed (shown in red at the bottom of the form).
    @Published var status: String?
    @Published var busy = false

    /// The trimmed title, or `placeholder` when it's empty.
    func title(or placeholder: String) -> String {
        title.nilIfBlank ?? placeholder
    }

    /// Runs `create` while showing the sheet as busy; a failure stays in the sheet.
    func run(_ create: () async throws -> Void) async {
        busy = true
        defer { busy = false }
        do {
            try await create()
        } catch {
            status = error.localizedDescription
        }
    }
}

/// Form chrome of both sheets: a title field, the sheet's own sections, the
/// error line, and Cancel / Create.
private struct NewItemForm<Fields: View>: View {
    @ObservedObject var model: NewItemModel
    let cancel: () -> Void
    let create: () -> Void
    @ViewBuilder let fields: Fields

    var body: some View {
        VStack(spacing: 0) {
            Form {
                Section("Title") {
                    TextField("Title", text: $model.title, axis: .vertical)
                        .font(.title2)
                        .lineLimit(1...3)
                }
                fields
                if let status = model.status {
                    Section {
                        Text(status).foregroundStyle(.red)
                    }
                }
            }
            .formStyle(.grouped)
            HStack {
                Button("Cancel", action: cancel)
                    .keyboardShortcut(.cancelAction)
                Spacer()
                Button("Create", action: create)
                    .keyboardShortcut(.defaultAction)
                    .disabled(model.busy)
                    .buttonStyle(.glassProminent)
            }
            .padding()
        }
        .frame(minWidth: 440, minHeight: 420)
    }
}

// MARK: - New event

final class NewEventModel: NewItemModel {
    @Published var location = ""
    @Published var notes = ""
    @Published var start: Date = Date()
    @Published var end: Date = Date().addingTimeInterval(3600)
    @Published var isAllDay = false
    @Published var calendarIdentifier: String = ""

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
        await run {
            try await store.createEvent(
                ConvertedContent(
                    title: title(or: "(No title)"),
                    notes: notes.nilIfBlank,
                    start: start,
                    end: end,       // an end before the start becomes start + 1 hour
                    isAllDay: isAllDay,
                    location: location.nilIfBlank,
                    containerName: "",
                    sourceKind: .event
                ),
                calendarIdentifier: calendarIdentifier.nilIfBlank
            )
        }
    }
}

struct NewEventSheet: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = NewEventModel()

    private var dateComponents: DatePickerComponents {
        model.isAllDay ? [.date] : [.date, .hourAndMinute]
    }

    var body: some View {
        NewItemForm(
            model: model,
            cancel: { store.showingNewEvent = false },
            create: { Task { await model.save(using: store) } }
        ) {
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
                DatePicker("Starts", selection: $model.start, displayedComponents: dateComponents)
                DatePicker("Ends", selection: $model.end, displayedComponents: dateComponents)
            }
            Section("Notes") {
                TextEditor(text: $model.notes)
                    .font(.body)
                    .frame(minHeight: 100)
            }
        }
        .onAppear { model.prepare(using: store) }
    }
}

// MARK: - New note

final class NewNoteModel: NewItemModel {
    @Published var body = ""

    func save(using store: Store) async {
        await run {
            try await store.createBlankNote(title: title(or: "Untitled note"), body: body)
        }
    }
}

struct NewNoteSheet: View {
    @EnvironmentObject var store: Store
    @StateObject private var model = NewNoteModel()

    var body: some View {
        NewItemForm(
            model: model,
            cancel: { store.showingNewNote = false },
            create: { Task { await model.save(using: store) } }
        ) {
            Section("Body") {
                TextEditor(text: $model.body)
                    .font(.body)
                    .frame(minHeight: 200)
            }
        }
    }
}
