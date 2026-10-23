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
    @EnvironmentObject var textAppearance: TextAppearance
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
                    .font(.system(size: textAppearance.bodyFontSize))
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

