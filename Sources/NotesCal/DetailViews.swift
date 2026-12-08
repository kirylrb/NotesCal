import SwiftUI
import AppKit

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
            case .reminder:
                ReminderDetail(item: item)
                    .id("\(item.id)-\(store.contentRevision)")
            }
        } else {
            ContentUnavailableView(
                "Nothing selected",
                systemImage: "tray",
                description: Text("Select an event, reminder or note.")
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
    @EnvironmentObject var textAppearance: TextAppearance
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
                if item.isRecurring {
                    Label("Repeating event", systemImage: "repeat")
                        .foregroundStyle(.secondary)
                }
                if item.hasEnded {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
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
                    Text(text)
                        .font(.system(size: textAppearance.bodyFontSize))
                        .textSelection(.enabled)
                }

                Divider()
                RelatedList(title: "Related notes", items: store.relatedNotes(for: item))

                HStack {
                    Button("Open in Calendar") { store.openInCalendar(item) }
                        .buttonStyle(.glassProminent)
                        .help("Edit this event in Calendar")
                    Button("New note for this event") {
                        Task { await store.createNote(for: item) }
                    }
                    .buttonStyle(.glass)
                    ConvertMenu(item: item)
                    Button("Delete", role: .destructive) {
                        store.requestDelete(item)
                    }
                    .buttonStyle(.glass)
                }
            }
            .padding(24)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

struct ReminderDetail: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var textAppearance: TextAppearance
    let item: TimelineItem

    private var dueText: String {
        item.isAllDay
            ? item.date.formatted(date: .complete, time: .omitted)
            : item.date.formatted(date: .complete, time: .shortened)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 8) {
                    Circle().fill(item.color).frame(width: 12, height: 12)
                    Text(item.container).foregroundStyle(.secondary)
                }
                Text(item.title).font(.largeTitle.bold())
                    .strikethrough(item.isCompleted)
                Label("Due " + dueText, systemImage: "bell")
                if item.isCompleted {
                    Label("Done", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                if let url = item.url {
                    Link(destination: url) {
                        Label(url.absoluteString, systemImage: "link")
                    }
                }
                if let text = item.detailText, !text.isEmpty {
                    Divider()
                    Text(text)
                        .font(.system(size: textAppearance.bodyFontSize))
                        .textSelection(.enabled)
                }

                Divider()
                HStack {
                    Button {
                        store.toggleReminderCompleted(item)
                    } label: {
                        Label(
                            item.isCompleted ? "Mark not done" : "Mark done",
                            systemImage: item.isCompleted ? "circle" : "checkmark.circle"
                        )
                    }
                    .buttonStyle(.glass)
                    Button("Open in Reminders") { store.openInReminders(item) }
                        .buttonStyle(.glassProminent)
                        .help("Edit this reminder in Reminders")
                    ConvertMenu(item: item)
                    Button("Delete", role: .destructive) {
                        store.requestDelete(item)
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
    @EnvironmentObject var textAppearance: TextAppearance
    let item: TimelineItem
    // Avoids @State (a macro that needs the full Xcode toolchain with some SDKs).
    @StateObject private var loader = NoteBodyLoader()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Label(item.container, systemImage: "folder").foregroundStyle(.secondary)
                Text(item.title).font(.largeTitle.bold())
                if let real = item.originalDate {
                    HStack(spacing: 8) {
                        Label(
                            "Moved to " + item.date.formatted(date: .abbreviated, time: .omitted)
                                + " · Edited " + real.formatted(date: .abbreviated, time: .shortened),
                            systemImage: "arrow.right.circle"
                        )
                        Button("Reset") { store.resetNoteDate(item) }
                            .buttonStyle(.link)
                    }
                } else {
                    Label(
                        "Edited " + item.date.formatted(date: .abbreviated, time: .shortened),
                        systemImage: "pencil"
                    )
                }
                Divider()

                if loader.loaded {
                    ForEach(Array(loader.blocks.enumerated()), id: \.offset) { _, block in
                        switch block {
                        case .text(let text):
                            Text(text)
                                .font(.system(size: textAppearance.bodyFontSize))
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

                    Menu {
                        ForEach(NotePriority.allCases) { p in
                            Button {
                                store.setNotePriority(p, for: item)
                            } label: {
                                HStack {
                                    Circle()
                                        .fill(p.color)
                                        .frame(width: 10, height: 10)
                                    Text(p.title)
                                    if store.notePriority(for: item) == p {
                                        Spacer()
                                        Image(systemName: "checkmark")
                                    }
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Circle()
                                .fill(store.notePriority(for: item).color)
                                .frame(width: 10, height: 10)
                            Text(store.notePriority(for: item).title)
                        }
                    }
                    .buttonStyle(.glass)
                    .help("Priority")

                    Button("Open in Notes") { store.openInNotes(item) }
                        .buttonStyle(.glassProminent)
                        .help("Edit this note in Notes")
                    ConvertMenu(item: item)
                    Button("Delete", role: .destructive) {
                        store.requestDelete(item)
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



/// "Convert to" (the original is removed) and "Copy as" (it's kept) for the
/// two other kinds. Title, text, time and options carry over.
struct ConvertMenuItems: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem

    private var targets: [ItemKind] {
        [ItemKind.event, .reminder, .note].filter { $0 != item.kind }
    }

    var body: some View {
        Section(item.isRecurring ? "Convert This Occurrence To" : "Convert To") {
            ForEach(targets, id: \.self) { kind in
                Button {
                    Task { await store.convert(item, to: kind) }
                } label: {
                    Label(kind.displayName, systemImage: kind.symbol)
                }
            }
        }
        Section("Copy As") {
            ForEach(targets, id: \.self) { kind in
                Button {
                    Task { await store.convert(item, to: kind, keepOriginal: true) }
                } label: {
                    Label(kind.displayName, systemImage: kind.symbol)
                }
            }
        }
    }
}

struct ConvertMenu: View {
    let item: TimelineItem

    var body: some View {
        Menu {
            ConvertMenuItems(item: item)
        } label: {
            Label("Convert", systemImage: "arrow.triangle.2.circlepath")
        }
        .buttonStyle(.glass)
        .help("Turn this into an event, reminder or note, keeping its text, time and options")
    }
}
