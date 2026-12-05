import SwiftUI
import AppKit
import UniformTypeIdentifiers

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
                                .onDrag {
                                    store.draggedItemID = item.id
                                    return NSItemProvider(object: Store.dragPayload(for: item) as NSString)
                                }
                                .dayDropTarget(section.day, row: item)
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

/// Lets timeline rows be dropped onto a day: events move in Calendar, notes get
/// a local date (Notes.app's edit date is read-only). Highlights while targeted.
private struct DayDropTarget: ViewModifier {
    @EnvironmentObject var store: Store
    let day: Date
    var row: TimelineItem? = nil

    func body(content: Content) -> some View {
        content
            .background {
                if store.dropTargetDay == day {
                    RoundedRectangle(cornerRadius: 6)
                        .fill(Color.accentColor.opacity(0.15))
                        .padding(-4)
                }
            }
            .onDrop(of: [.utf8PlainText], delegate: DayDropDelegate(store: store, day: day, row: row))
    }
}

/// Drop handling for a timeline day. Unlike `dropDestination`, a delegate can
/// refuse a drop while hovering, so the cursor shows "not allowed" (used for
/// reminders dragged into the past) and the day isn't highlighted.
private struct DayDropDelegate: DropDelegate {
    let store: Store
    let day: Date
    let row: TimelineItem?

    func dropEntered(info: DropInfo) {
        if store.canDrop(onto: day) { store.setDropTarget(day, targeted: true) }
    }

    func dropExited(info: DropInfo) {
        if store.dropTargetDay == day { store.setDropTarget(day, targeted: false) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: store.canDrop(onto: day) ? .move : .forbidden)
    }

    func validateDrop(info: DropInfo) -> Bool { store.canDrop(onto: day) }

    func performDrop(info: DropInfo) -> Bool {
        guard store.canDrop(onto: day),
              let provider = info.itemProviders(for: [.utf8PlainText]).first else { return false }
        let day = day, row = row, store = store
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let payload = object as? String else { return }
            Task { @MainActor in _ = store.handleDrop([payload], onto: day, row: row) }
        }
        return true
    }
}

extension View {
    func dayDropTarget(_ day: Date, row: TimelineItem? = nil) -> some View {
        modifier(DayDropTarget(day: day, row: row))
    }
}

struct RowView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var textAppearance: TextAppearance
    let item: TimelineItem

    private var isDone: Bool { store.isDone(item) }

    private var subtitle: String {
        switch item.kind {
        case .event:
            if let loc = item.location, !loc.isEmpty { return "\(item.container) · \(loc)" }
            return item.container
        case .note:
            return "Note · \(item.container)"
        case .reminder:
            return "Reminder · \(item.container)"
        }
    }

    private var trailingLabel: String {
        if item.kind == .event && item.isAllDay { return "All day" }
        if item.kind == .reminder && item.isAllDay { return "" }
        return item.date.formatted(date: .omitted, time: .shortened)
    }

    var body: some View {
        HStack(spacing: 10) {
            if item.kind == .note {
                let priority = store.notePriority(for: item)
                Button {
                    store.toggleNoteCompleted(item)
                } label: {
                    ChecklistCircle(isOn: isDone, color: isDone ? Color.secondary : priority.color)
                        .help(priority.title)
                }
                .buttonStyle(.plain)
                .frame(width: 22)
            } else if item.kind == .reminder {
                Button {
                    store.toggleReminderCompleted(item)
                } label: {
                    ChecklistCircle(isOn: isDone, color: item.color.opacity(isDone ? 0.6 : 1))
                }
                .buttonStyle(.plain)
                .frame(width: 22)
                .help(isDone ? "Mark not done in Reminders" : "Mark done in Reminders")
            } else {
                Image(systemName: isDone ? "checkmark.circle.fill" : "calendar")
                    .foregroundStyle(item.color.opacity(isDone ? 0.6 : 1))
                    .frame(width: 22)
                    .help(isDone ? "Done (event has ended)" : "")
            }
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 4) {
                    Text(item.title)
                        .font(.system(size: textAppearance.bodyFontSize))
                        .help(item.originalDate.map { "Moved in NotesCal. Last edited " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")
                        .lineLimit(1)
                        .strikethrough(isDone)
                        .foregroundStyle(isDone ? .secondary : .primary)
                    if item.isRecurring {
                        Image(systemName: "repeat")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help("Repeating event")
                            .accessibilityLabel("Repeating")
                    }
                }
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

