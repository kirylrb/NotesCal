import SwiftUI
import AppKit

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
                                .dayDropTarget(section.day)
                        }
                        ForEach(section.items) { item in
                            RowView(item: item).tag(item.id)
                                .draggable(Store.dragPayload(for: item))
                                .dayDropTarget(section.day)
                        }
                    } header: {
                        Text(Self.title(for: section.day))
                            .foregroundStyle(store.dropTargetDay == section.day ? Color.accentColor : .secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                            .dayDropTarget(section.day)
                            .id(section.day)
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
        let items = store.allNotesItems
        List(selection: $store.selection) {
            ForEach(items) { item in
                RowView(item: item, showsDate: true).tag(item.id)
            }
        }
        .overlay {
            ListEmptyOverlay(
                isEmpty: items.isEmpty,
                search: store.search,
                title: "No notes",
                systemImage: "note.text",
                emptyDescription: "Notes from the selected folders will appear here."
            )
        }
    }
}

/// Lets timeline rows be dropped onto a day: events move in Calendar, notes get
/// a local date (Notes.app's edit date is read-only). Highlights while targeted.
private struct DayDropTarget: ViewModifier {
    @EnvironmentObject var store: Store
    let day: Date

    func body(content: Content) -> some View {
        content
            .background {
                if store.dropTargetDay == day {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.accentColor.opacity(0.15))
                        .padding(-4)
                }
            }
            .dropDestination(for: String.self) { payloads, _ in
                store.handleDrop(payloads, onto: day)
            } isTargeted: { targeted in
                store.setDropTarget(day, targeted: targeted)
            }
    }
}

extension View {
    func dayDropTarget(_ day: Date) -> some View { modifier(DayDropTarget(day: day)) }
}

struct RowView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var textAppearance: TextAppearance
    let item: TimelineItem
    var showsDate = false

    /// Notes the user marked done, and calendar events that have already ended.
    private var isDone: Bool {
        switch item.kind {
        case .note: return store.isNoteCompleted(item)
        case .event: return item.hasEnded
        }
    }

    private var subtitle: String {
        if showsDate {
            return item.container + " · Edited " + item.date.formatted(.relative(presentation: .named))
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
                let priority = store.notePriority(for: item)
                Button {
                    store.toggleNoteCompleted(item)
                } label: {
                    Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(isDone ? Color.secondary : priority.color)
                        .help(priority.title)
                }
                .buttonStyle(.plain)
                .frame(width: 22)
            } else {
                Image(systemName: isDone ? "checkmark.circle.fill" : "calendar")
                    .foregroundStyle(item.color.opacity(isDone ? 0.6 : 1))
                    .frame(width: 22)
                    .help(isDone ? "Done (event has ended)" : "")
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(item.title)
                    .font(.system(size: textAppearance.bodyFontSize))
                    .help(item.originalDate.map { "Moved in NotesCal. Last edited " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
                    .lineLimit(1)
                    .strikethrough(isDone)
                    .foregroundStyle(isDone ? .secondary : .primary)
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
        .contextMenu {
            if item.kind == .note, let real = item.originalDate {
                Button("Reset to Edit Date (\(real.formatted(date: .abbreviated, time: .omitted)))") {
                    store.resetNoteDate(item)
                }
            }
        }
    }
}

