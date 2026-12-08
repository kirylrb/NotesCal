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
                Text(title).scaledFont(.headline)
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

/// Page that every detail view uses: its action buttons in a bar at the top,
/// which stays put, over the scrolling content.
private struct DetailPage<Actions: View, Content: View>: View {
    @ViewBuilder let actions: Actions
    @ViewBuilder let content: Content

    var body: some View {
        VStack(spacing: 0) {
            actions
                // Leading, and never wider than the column: the bar mustn't
                // push the column wider than the window leaves it.
                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24)
                .padding(.vertical, 10)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) { content }
                    .padding(24)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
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

/// The action row, in the same order for every kind: Open in its app, the
/// kind's own buttons, Priority (notes and events), Convert, Delete.
private struct DetailActions<Extras: View>: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    @ViewBuilder let extras: Extras

    init(item: TimelineItem, @ViewBuilder extras: () -> Extras = { EmptyView() }) {
        self.item = item
        self.extras = extras()
    }

    var body: some View {
        // Full labels when they fit; otherwise icons only (with help tags),
        // except Open and Priority, so the bar fits the narrowest column.
        ViewThatFits(in: .horizontal) {
            row
            row.labelStyle(.iconOnly).menuIndicator(.hidden)
        }
    }

    private var row: some View {
        HStack {
            openButton
            extras
            priorityMenu
            ConvertMenu(item: item)
            Spacer(minLength: 0)
            Button(role: .destructive) {
                store.requestDelete(item)
            } label: {
                Label("Delete", systemImage: "trash")
            }
            .glassButtonStyle()
            .help("Delete")
        }
        // Buttons keep their full size rather than truncating, so ViewThatFits
        // sees the real width and switches to icons instead.
        .fixedSize(horizontal: true, vertical: false)
    }

    /// "Open in Calendar/Reminders/Notes": the prominent button.
    private var openButton: some View {
        let (title, help): (String, String) = switch item.kind {
        case .event: ("Open in Calendar", "Edit this event in Calendar")
        case .reminder: ("Open in Reminders", "Edit this reminder in Reminders")
        case .note: ("Open in Notes", "Edit this note in Notes")
        }
        return Button(title) {
            switch item.kind {
            case .event: store.openInCalendar(item)
            case .reminder: store.openInReminders(sourceID: item.sourceID)
            case .note: store.openInNotes(item)
            }
        }
        .glassProminentButtonStyle()
        .help(help)
    }

    @ViewBuilder private var priorityMenu: some View {
        switch item.kind {
        case .event:
            PriorityMenu(item: item, current: store.eventPriority(for: item))
                .help("Priority: moves the event to that priority's calendar")
        case .note:
            PriorityMenu(item: item, current: store.notePriority(for: item))
                .help("Priority")
        case .reminder:
            EmptyView()
        }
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
            DetailActions(item: item) {
                Button {
                    Task { await store.createNote(for: item) }
                } label: {
                    Label("New note for this event", systemImage: "note.text.badge.plus")
                }
                .glassButtonStyle()
                .help("New note for this event")
            }
        } content: {
            ContainerHeader(item: item)
            Text(item.title).scaledFont(.largeTitle, weight: .bold)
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
            DetailActions(item: item)
        } content: {
            ContainerHeader(item: item)
            Text(item.title).scaledFont(.largeTitle, weight: .bold)
                .strikethrough(item.isCompleted)
            Label("Due " + dueText, systemImage: "bell")
            if item.isCompleted { DoneLabel() }
            LinkAndNotes(item: item)
        }
    }
}

struct NoteDetail: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    // Avoids @State (a macro that needs the full Xcode toolchain with some SDKs).
    @StateObject private var loader = NoteBodyLoader()

    private var isCompleted: Bool { store.isNoteCompleted(item) }

    var body: some View {
        DetailPage {
            DetailActions(item: item) {
                Button {
                    store.toggleNoteCompleted(item)
                } label: {
                    Label(
                        isCompleted ? "Mark incomplete" : "Mark done",
                        systemImage: isCompleted ? "circle" : "checkmark.circle"
                    )
                }
                .glassButtonStyle()
                .help(isCompleted ? "Mark incomplete" : "Mark done")
            }
        } content: {
            Label(item.container, systemImage: "folder").foregroundStyle(.secondary)
            Text(item.title).scaledFont(.largeTitle, weight: .bold)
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
        }
        .task(id: "\(item.id)-\(store.contentRevision)") {
            await loader.load(item, using: store)
        }
    }
}

/// Priority picker of the note and event detail views. `current` is nil for
/// an event outside the priority calendars.
private struct PriorityMenu: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    let current: NotePriority?

    var body: some View {
        Menu {
            ForEach(NotePriority.allCases) { p in
                // A Toggle gets the menu's native checkmark for the current one.
                Toggle(isOn: Binding(
                    get: { current == p },
                    set: { _ in store.setPriority(p, for: item) }
                )) {
                    Label {
                        Text(p.title)
                    } icon: {
                        PriorityDot(priority: p)
                    }
                }
            }
        } label: {
            if let current {
                Label {
                    Text(current.title)
                } icon: {
                    PriorityDot(priority: current)
                }
                .labelStyle(.titleAndIcon)
            } else {
                Text("Priority")
            }
        }
        .glassButtonStyle()
    }
}

/// The priority's colored dot as a non-template image: menus are native
/// NSMenus, which drop SwiftUI shapes and recolor template symbols.
private struct PriorityDot: View {
    let priority: NotePriority

    var body: some View {
        Image(nsImage: Self.image(NSColor(priority.color)))
    }

    static func image(_ color: NSColor) -> NSImage {
        let image = NSImage(size: NSSize(width: 10, height: 10), flipped: false) { rect in
            color.setFill()
            NSBezierPath(ovalIn: rect).fill()
            return true
        }
        image.isTemplate = false
        return image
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
        .glassButtonStyle()
        .help("Turn this into an event, reminder or note, keeping its text, time and options")
    }
}
