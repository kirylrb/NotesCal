import SwiftUI
import AppKit
import UniformTypeIdentifiers


// MARK: - Timeline (dated)

/// The day-grouped timeline. A ScrollView with a LazyVStack rather than a
/// List: a macOS List is an NSTableView, which takes over drags inside it and
/// delivered drops to the wrong row (or not at all), so rows were not
/// reliably movable between days. Selection is handled here instead.
struct TimelineList: View {
    @EnvironmentObject var store: Store

    /// Leading and trailing inset of the day headers and rows, so their text
    /// lines up with the "Timeline" title in the toolbar above.
    static let inset: CGFloat = 10

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                    ForEach(store.sections) { section in
                        let isToday = Calendar.current.isDateInToday(section.day)
                        Section {
                            if section.items.isEmpty {
                                Text("Nothing scheduled")
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                    .todayBand(isToday)
                                    .dayDropTarget(section.day)
                            }
                            ForEach(section.items) { item in
                                TimelineRow(item: item, isSelected: store.selection == item.id)
                                    .todayBand(isToday)
                                    .dayDropTarget(section.day, row: item)
                            }
                        } header: {
                            DayHeader(day: section.day, count: section.items.count,
                                      isToday: isToday, isTargeted: store.dropTargetDay == section.day)
                                .contentShape(Rectangle())
                                .dayDropTarget(section.day)
                                .accessibilityIdentifier(TimelineLogic.dayIdentifier(section.day, calendar: .current))
                                .id(section.day)
                        }
                    }
                }
                .padding(.horizontal, Self.inset)
                .padding(.bottom, 12)
            }
            // Rows stop at the toolbar instead of scrolling on under it, since
            // the toolbar has no background of its own here (below).
            .clipped()
            .background(Color(nsColor: .textBackgroundColor))
            // The system toolbar background began a few points left of this
            // column, over the sidebar's edge, so the bar didn't line up with
            // the list. Without it, the list's own background runs up behind
            // the "Timeline" title in one straight column.
            .toolbarBackground(.hidden, for: .windowToolbar)
            .focusable()
            .focusEffectDisabled()
            .onKeyPress(.downArrow) { moveSelection(by: 1, proxy) }
            .onKeyPress(.upArrow) { moveSelection(by: -1, proxy) }
            .onChange(of: store.events.count) { scrollToToday(proxy) }
            .onChange(of: store.notes.count) { scrollToToday(proxy) }
            .onChange(of: store.range) { scrollToToday(proxy) }
            .accessibilityIdentifier("timeline")
        }
    }

    /// Arrow keys move the selection through the visible rows, like a List.
    private func moveSelection(by step: Int, _ proxy: ScrollViewProxy) -> KeyPress.Result {
        let items = store.sections.flatMap(\.items)
        guard !items.isEmpty else { return .ignored }
        let next: Int
        if let current = store.selection, let i = items.firstIndex(where: { $0.id == current }) {
            next = (i + step).clamped(to: 0...(items.count - 1))
        } else {
            next = step > 0 ? 0 : items.count - 1
        }
        store.selection = items[next].id
        proxy.scrollTo(TimelineRow.viewID(items[next]))
        return .handled
    }

    private func scrollToToday(_ proxy: ScrollViewProxy) {
        let today = Calendar.current.startOfDay(for: Date())
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            proxy.scrollTo(today, anchor: .top)
        }
    }
}

/// One selectable, draggable timeline row with a hairline under it.
private struct TimelineRow: View {
    @EnvironmentObject var store: Store
    let item: TimelineItem
    let isSelected: Bool

    /// View identity: the item and the day it's shown under. A row moved to
    /// another day is then a new view, so its accessibility identifier (which
    /// names the day) is rebuilt instead of keeping the old day.
    static func viewID(_ item: TimelineItem) -> String {
        item.id + "@" + TimelineLogic.dayKey(item.date, calendar: .current)
    }

    var body: some View {
        VStack(spacing: 0) {
            RowView(item: item)
                .padding(.horizontal, 6)
                // Selection spans the timeline's full width, square-edged,
                // like the today band.
                .background {
                    if isSelected {
                        Color.accentColor.opacity(0.18)
                            .padding(.horizontal, -TimelineList.inset)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { store.selection = item.id }
            TimelineRule()
        }
        .id(Self.viewID(item))
        .onDrag {
            store.draggedItemID = item.id
            DragTrace.note("drag started: \(item.kind.rawValue)")
            return NSItemProvider(object: Store.dragPayload(for: item) as NSString)
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(TimelineLogic.rowIdentifier(item, calendar: .current))
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }
}

/// Todoist-style day header: bold relative day ("Today"), the date in a lighter
/// weight and the number of items; a hairline under it.
private struct DayHeader: View {
    let day: Date
    let count: Int
    let isToday: Bool
    let isTargeted: Bool

    private var name: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return "Today" }
        if cal.isDateInTomorrow(day) { return "Tomorrow" }
        if cal.isDateInYesterday(day) { return "Yesterday" }
        return day.formatted(.dateTime.weekday(.wide))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(name)
                    .scaledFont(.heading)
                    .foregroundStyle(isTargeted || isToday ? Color.accentColor : .primary)
                Text(day.formatted(.dateTime.day().month(.abbreviated)))
                    .scaledFont(.secondary)
                    .foregroundStyle(isToday ? Color.accentColor.opacity(0.8) : .secondary)
                if count > 0 {
                    Text("\(count)")
                        .scaledFont(.secondary, monospacedDigit: true)
                        .foregroundStyle(.tertiary)
                }
            }
            TimelineRule()
        }
        .padding(.top, 8)
        .todayBand(isToday)
        // Opaque under the band, since the header stays pinned over the rows
        // scrolling under it.
        .background(Color(nsColor: .textBackgroundColor))
    }
}

/// The one hairline used in the timeline, under day headers and rows alike:
/// full width, one device pixel, in the system separator color.
private struct TimelineRule: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(maxWidth: .infinity)
            .frame(height: 1 / displayScale)
    }
}

private extension View {
    /// A faint accent band behind today's header and rows, across the
    /// timeline's full width (past its horizontal padding).
    func todayBand(_ isToday: Bool) -> some View {
        background {
            if isToday {
                Color.accentColor.opacity(0.06).padding(.horizontal, -TimelineList.inset)
            }
        }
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
            .dropHighlight(store.dropTargetDay == day, outset: 4)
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

    // Highlight changes are deferred: AppKit can call these while SwiftUI is
    // updating views, and publishing then is undefined behavior.
    func dropEntered(info: DropInfo) {
        DragTrace.note("drag entered day \(day.formatted(date: .abbreviated, time: .omitted))")
        guard store.canDrop(onto: day) else { return }
        let store = store, day = day
        DispatchQueue.main.async { store.setDropTarget(day, targeted: true) }
    }

    func dropExited(info: DropInfo) {
        let store = store, day = day
        DispatchQueue.main.async { store.setDropTarget(day, targeted: false) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        // .copy, not .move: drags started with onDrag only offer copy, and a
        // proposal the source doesn't allow makes AppKit refuse every drop.
        DropProposal(operation: store.canDrop(onto: day) ? .copy : .forbidden)
    }

    func validateDrop(info: DropInfo) -> Bool { store.canDrop(onto: day) }

    func performDrop(info: DropInfo) -> Bool {
        guard store.canDrop(onto: day),
              let provider = info.itemProviders(for: [.utf8PlainText]).first else { return false }
        let day = day, row = row, store = store
        DragTrace.note("drop on day \(day.formatted(date: .abbreviated, time: .omitted)), \(row == nil ? "header" : "row")")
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

/// Timeline row, Todoist-style: a round priority-colored checkbox (or a color
/// bar for events), the title, a small meta line (time, place, repeat) and the
/// list/calendar/folder on the right. System fonts, colors and SF Symbols.
struct RowView: View {
    @EnvironmentObject var store: Store
    @Environment(\.textScale) private var scale
    let item: TimelineItem

    private var isDone: Bool { store.isDone(item) }

    /// Notes: priority color. Reminders and events: their list's or calendar's color.
    private var tint: Color {
        item.kind == .note ? store.notePriority(for: item).color : item.color
    }

    /// Open reminder whose due time has passed (shown in red, as Todoist marks overdue).
    private var isOverdue: Bool {
        guard item.kind == .reminder, !item.isCompleted else { return false }
        return item.isAllDay
            ? Calendar.current.startOfDay(for: item.date) < Calendar.current.startOfDay(for: Date())
            : item.date < Date()
    }

    private var timeText: String? {
        switch item.kind {
        case .event:
            if item.isAllDay { return "All day" }
            let start = item.date.formatted(date: .omitted, time: .shortened)
            guard let end = item.endDate else { return start }
            return start + " – " + end.formatted(date: .omitted, time: .shortened)
        case .reminder:
            return item.isAllDay ? nil : item.date.formatted(date: .omitted, time: .shortened)
        case .note:
            return item.date.formatted(date: .omitted, time: .shortened)
        }
    }

    private var timeSymbol: String {
        switch item.kind {
        case .event: return "clock"
        // Not "bell": the reminder's own mark at the row's start is a bell already.
        case .reminder: return "clock"
        case .note: return item.originalDate == nil ? "pencil" : "arrow.right"
        }
    }

    /// First line of an event's or reminder's notes, like Todoist's description line.
    private var descriptionLine: String? {
        guard item.kind != .note,
              let first = item.detailText?
                .split(whereSeparator: \.isNewline).first?
                .trimmingCharacters(in: .whitespaces),
              !first.isEmpty else { return nil }
        return first
    }

    var body: some View {
        // The checkbox, reminder bell or event bar sits centered on the whole
        // text block; the list/calendar/folder stays on the title's line.
        HStack(alignment: .center, spacing: 10) {
            leading

            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(item.title)
                        .scaledFont(.body)
                        .lineLimit(2)
                        .strikethrough(isDone, color: .secondary)
                        .foregroundStyle(isDone ? .secondary : .primary)
                        .help(item.originalDate.map { "Moved in NotesCal. Last edited " + $0.formatted(date: .abbreviated, time: .shortened) } ?? "")

                    Spacer(minLength: 8)

                    Label {
                        Text(item.container).lineLimit(1)
                    } icon: {
                        Image(systemName: item.kind.containerSymbol).foregroundStyle(item.kind == .note ? Color.notesFolder : item.color)
                    }
                    .scaledFont(.secondary)
                    .foregroundStyle(.secondary)
                    .labelStyle(.titleAndIcon)
                }

                if let descriptionLine {
                    Text(descriptionLine)
                        .scaledFont(.secondary)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                meta
            }
        }
        .padding(.vertical, 5)
        .opacity(isDone ? 0.75 : 1)
        .contextMenu {
            if item.kind == .note, let real = item.originalDate {
                Button("Reset to Edit Date (\(real.formatted(date: .abbreviated, time: .omitted)))") {
                    store.resetNoteDate(item)
                }
            }
            ConvertMenuItems(item: item)
        }
    }

    @ViewBuilder private var leading: some View {
        switch item.kind {
        case .note:
            Button {
                store.toggleNoteCompleted(item)
            } label: {
                TodoCircle(isOn: isDone, color: tint, size: 18 * scale)
            }
            .buttonStyle(.plain)
            .help(store.notePriority(for: item).title)
            .accessibilityLabel(isDone ? "Mark not done" : "Mark done")
        case .reminder:
            // Not a checkbox: reminders are checked off in Reminders, not here.
            Image(systemName: "bell.fill")
                .scaledFont(size: 13)
                .foregroundStyle(tint.opacity(isDone ? 0.4 : 1))
                .frame(width: 18 * scale, height: 18 * scale)
                .help(isDone ? "Done in Reminders" : item.container)
                .accessibilityLabel(isDone ? "Reminder, done" : "Reminder")
        case .event:
            // Events aren't tasks: a calendar-colored bar, like calendar items in Todoist.
            Capsule()
                .fill(tint.opacity(isDone ? 0.4 : 1))
                .frame(width: 4, height: 18 * scale)
                .frame(width: 18 * scale)
                .help(isDone ? "Done (event has ended)" : item.container)
        }
    }

    private var meta: some View {
        HStack(spacing: 10) {
            if let timeText {
                Label(timeText, systemImage: timeSymbol)
                    .foregroundStyle(isOverdue ? Color.red : Color.secondary)
            }
            if let loc = item.location, !loc.isEmpty {
                Label(loc, systemImage: "mappin")
                    .lineLimit(1)
            }
            if item.isRecurring {
                Image(systemName: "repeat")
                    .help("Repeating event")
                    .accessibilityLabel("Repeating")
            }
            if item.kind == .note {
                Label(store.notePriority(for: item).title, systemImage: "flag")
                    .foregroundStyle(tint)
            }
        }
        .scaledFont(.secondary)
        .foregroundStyle(.secondary)
        .labelStyle(.titleAndIcon)
        .imageScale(.small)
    }
}

/// Todoist-style round checkbox: a ring in the priority/list color with a light
/// tint inside; filled with a white checkmark when done.
struct TodoCircle: View {
    let isOn: Bool
    let color: Color
    var size: CGFloat = 18

    var body: some View {
        ZStack {
            Circle().fill(isOn ? color : color.opacity(0.12))
            Circle().strokeBorder(color, lineWidth: 1.5)
            if isOn {
                Image(systemName: "checkmark")
                    .font(.system(size: size * 0.5, weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: size, height: size)
        .contentShape(Circle())
    }
}
