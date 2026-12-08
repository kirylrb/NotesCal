import SwiftUI
import AppKit

// MARK: - Detail

struct DetailView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        if let item = store.item(withID: store.selection) {
            Group {
                switch item.kind {
                case .event: EventDetail(item: item)
                case .note: NoteDetail(item: item)
                case .reminder: ReminderDetail(item: item)
                }
            }
            .id("\(item.id)-\(store.contentRevision)")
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

// MARK: - Shared detail pieces

/// Scrolling page that every detail view uses.
private struct DetailPage<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) { content }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// Selectable body text at the user's text size (⌘+ / ⌘-).
private struct BodyText: View {
    @EnvironmentObject var textAppearance: TextAppearance
    let text: String

    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text)
            .font(.system(size: textAppearance.bodyFontSize))
            .textSelection(.enabled)
    }
}

/// Calendar or list name with its color dot, above an event's or reminder's title.
private struct ContainerHeader: View {
    let item: TimelineItem

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(item.color).frame(width: 12, height: 12)
            Text(item.container).foregroundStyle(.secondary)
        }
    }
}

/// An event's or reminder's link and notes, when it has them.
private struct LinkAndNotes: View {
    let item: TimelineItem

    var body: some View {
        if let url = item.url {
            Link(destination: url) {
                Label(url.absoluteString, systemImage: "link")
            }
        }
        if let text = item.detailText, !text.isEmpty {
            Divider()
            BodyText(text)
        }
    }
}

/// "Done" under the title of an ended event or checked-off reminder.
private struct DoneLabel: View {
    var body: some View {
        Label("Done", systemImage: "checkmark.circle.fill")
            .foregroundStyle(.secondary)
    }
}

/// The action row: the kind's own buttons, then Convert and Delete.
private struct DetailActions<Leading: View>: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    @ViewBuilder let leading: Leading

    var body: some View {
        HStack {
            leading
            ConvertMenu(item: item)
            Button("Delete", role: .destructive) {
                store.requestDelete(item)
            }
            .buttonStyle(.glass)
        }
    }
}

/// "Open in Calendar/Reminders/Notes": the prominent button of each detail view.
private struct OpenInAppButton: View {
    let title: String
    let help: String
    let action: () -> Void

    var body: some View {
        Button(title, action: action)
            .buttonStyle(.glassProminent)
            .help(help)
    }
}

// MARK: - Event, reminder, note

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
        DetailPage {
            ContainerHeader(item: item)
            Text(item.title).font(.largeTitle.bold())
            Label(whenText, systemImage: "clock")
            if item.isRecurring {
                Label("Repeating event", systemImage: "repeat")
                    .foregroundStyle(.secondary)
            }
            if item.hasEnded { DoneLabel() }
            if let loc = item.location, !loc.isEmpty {
                Label(loc, systemImage: "mappin.and.ellipse")
            }
            LinkAndNotes(item: item)

            Divider()
            RelatedList(title: "Related notes", items: store.relatedNotes(for: item))

            DetailActions(item: item) {
                OpenInAppButton(title: "Open in Calendar", help: "Edit this event in Calendar") {
                    store.openInCalendar(item)
                }
                Button("New note for this event") {
                    Task { await store.createNote(for: item) }
                }
                .buttonStyle(.glass)
            }
        }
    }
}

struct ReminderDetail: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem

    private var dueText: String {
        item.date.formatted(date: .complete, time: item.isAllDay ? .omitted : .shortened)
    }

    var body: some View {
        DetailPage {
            ContainerHeader(item: item)
            Text(item.title).font(.largeTitle.bold())
                .strikethrough(item.isCompleted)
            Label("Due " + dueText, systemImage: "bell")
            if item.isCompleted { DoneLabel() }
            LinkAndNotes(item: item)

            Divider()
            DetailActions(item: item) {
                OpenInAppButton(title: "Open in Reminders", help: "Edit this reminder in Reminders") {
                    store.openInReminders(sourceID: item.sourceID)
                }
            }
        }
    }
}

struct NoteDetail: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    // Avoids @State (a macro that needs the full Xcode toolchain with some SDKs).
    @StateObject private var loader = NoteBodyLoader()

    private var priority: NotePriority { store.notePriority(for: item) }
    private var isCompleted: Bool { store.isNoteCompleted(item) }

    var body: some View {
        DetailPage {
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
                    Group {
                        switch block {
                        case .text(let text): BodyText(text)
                        case .image(let url): NoteImageThumb(url: url)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else if let failure = loader.failure {
                Text(failure).foregroundStyle(.secondary)
            } else {
                ProgressView()
            }

            Divider()
            RelatedList(title: "Related events", items: store.relatedEvents(for: item))

            DetailActions(item: item) {
                Button {
                    store.toggleNoteCompleted(item)
                } label: {
                    Label(
                        isCompleted ? "Mark incomplete" : "Mark done",
                        systemImage: isCompleted ? "circle" : "checkmark.circle"
                    )
                }
                .buttonStyle(.glass)

                Menu {
                    ForEach(NotePriority.allCases) { p in
                        Button {
                            store.setNotePriority(p, for: item)
                        } label: {
                            HStack {
                                PriorityDot(priority: p)
                                Text(p.title)
                                if priority == p {
                                    Spacer()
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        PriorityDot(priority: priority)
                        Text(priority.title)
                    }
                }
                .buttonStyle(.glass)
                .help("Priority")

                OpenInAppButton(title: "Open in Notes", help: "Edit this note in Notes") {
                    store.openInNotes(item)
                }
            }
        }
        .task(id: "\(item.id)-\(store.contentRevision)") {
            await loader.load(item, using: store)
        }
    }
}

private struct PriorityDot: View {
    let priority: NotePriority

    var body: some View {
        Circle().fill(priority.color).frame(width: 10, height: 10)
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



/// "Convert to" the two other kinds. The original is removed (with copies
/// NotesCal made of it), so nothing is left twice. Title, text, time and
/// options carry over.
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
