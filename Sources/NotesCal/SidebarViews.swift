import SwiftUI
import AppKit

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        List {
            if let issue = store.calendarIssue {
                IssueView(text: issue, pane: "Privacy_Calendars")
            }
            if let issue = store.notesIssue {
                IssueView(text: issue, pane: "Privacy_Automation")
            }

            Section("Calendars") {
                // Priority calendars first, in priority order, then the rest.
                let priorityNames = Set(NotePriority.allCases.map(\.title))
                ForEach(NotePriority.allCases) { p in
                    if let source = store.calendarSources.first(where: { $0.name == p.title }) {
                        PriorityCalendarRow(source: source, priority: p)
                    }
                }
                Divider()
                ForEach(store.calendarSources.filter { !priorityNames.contains($0.name) }) {
                    SourceToggle(source: $0)
                }
            }
            Section("Notes") {
                Toggle("All notes", isOn: Binding(
                    get: { !store.hideNotesInTimeline },
                    set: { store.hideNotesInTimeline = !$0 }
                ))
                ForEach(store.noteSources) { SourceToggle(source: $0) }
                    .disabled(store.hideNotesInTimeline)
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
                Circle()
                    .fill(source.color)
                    .frame(width: 8, height: 8)
                Text(source.name)
            }
        }
    }
}

/// A priority calendar ("Do first", …). Its switch hides the calendar's events
/// and notes with that priority. Drop a note here to make it an event in this
/// calendar; drag the row onto a note to give the note this priority.
struct PriorityCalendarRow: View {
    @EnvironmentObject var store: Store
    let source: SourceInfo
    let priority: NotePriority

    var body: some View {
        SourceToggle(source: source)
            .padding(2)
            .background {
                if store.dropTargetPriority == priority {
                    RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.15))
                }
            }
            .help("Drop a note here to make it an event in “\(priority.title)”. Drag this onto a note to give it this priority.")
            .draggable(Store.dragPayload(for: priority))
            .dropDestination(for: String.self) { payloads, _ in
                store.handlePriorityDrop(payloads, onto: priority)
            } isTargeted: { targeted in
                if targeted {
                    store.dropTargetPriority = priority
                } else if store.dropTargetPriority == priority {
                    store.dropTargetPriority = nil
                }
            }
    }
}

struct IssueView: View {
    let text: String
    let pane: String

    var body: some View {
        Section {
            Text(text)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .font(.caption)
        }
    }
}
