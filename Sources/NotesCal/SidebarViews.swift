import SwiftUI
import AppKit

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var store: Store

    var body: some View {
        List {
            // Problems with Calendar, Reminders or Notes, each with a link to its privacy pane.
            ForEach([
                (store.calendarIssue, "Privacy_Calendars"),
                (store.remindersIssue, "Privacy_Reminders"),
                (store.notesIssue, "Privacy_Automation"),
            ], id: \.1) { issue, pane in
                if let issue { IssueView(text: issue, pane: pane) }
            }

            Section("Calendars") {
                // Priority calendars first, in priority order, then the rest.
                let priorityNames = Set(NotePriority.allCases.map(\.title))
                ForEach(NotePriority.allCases) { p in
                    if let source = store.calendarSources.first(where: { $0.name == p.title }) {
                        PriorityCalendarRow(source: source, priority: p)
                    }
                }
                // A little extra space (no rule) between the priority calendars
                // and the rest, as in Calendar's sidebar.
                let others = store.calendarSources.filter { !priorityNames.contains($0.name) }
                ForEach(others) { source in
                    SourceToggle(source: source)
                        .padding(.top, source.id == others.first?.id ? 8 : 0)
                }
            }
            if !store.reminderSources.isEmpty {
                Section("Reminders") {
                    ForEach(store.reminderSources) { SourceToggle(source: $0) }
                }
            }
            Section("Notes") {
                Toggle("All notes", isOn: Binding(
                    get: { !store.hideNotesInTimeline },
                    set: { store.hideNotesInTimeline = !$0 }
                ))
                .toggleStyle(ColoredCheckboxStyle(color: .notesFolder))
                ForEach(store.noteSources) { SourceToggle(source: $0) }
                    .disabled(store.hideNotesInTimeline)
            }
            // Done items of every kind (see Store.isDone); off by default to
            // keep the timeline short.
            Section("Show") {
                Toggle("Completed", isOn: Binding(
                    get: { !store.hideCompleted },
                    set: { store.hideCompleted = !$0 }
                ))
                .toggleStyle(ColoredCheckboxStyle(color: .gray))
                .help("Show done items: notes marked done, checked-off reminders and events that have ended")
            }
        }
        .listStyle(.sidebar)
    }
}

struct SourceToggle: View {
    @EnvironmentObject var store: Store
    let source: SourceInfo

    var body: some View {
        Toggle(source.name, isOn: store.visibility(for: source.key))
            // Smart folders use a gear (as in Notes) in place of the checkbox.
            .toggleStyle(ColoredCheckboxStyle(color: source.color, gear: source.isSmartFolder))
            .help(source.isSmartFolder ? "Smart folder: shows notes from other folders" : "")
    }
}

/// Checkbox filled with the calendar's (or folder's) own color, like the
/// calendar list in Apple's Calendar app.
struct ColoredCheckboxStyle: ToggleStyle {
    let color: Color
    /// Draw a gear (filled when on, outlined when off) instead of a box.
    var gear = false
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.textScale) private var scale

    func makeBody(configuration: Configuration) -> some View {
        Button {
            configuration.isOn.toggle()
        } label: {
            HStack(spacing: 7) {
                if gear {
                    Image(systemName: configuration.isOn ? "gearshape.fill" : "gearshape")
                        .scaledFont(size: 13, weight: .medium)
                        .foregroundStyle(configuration.isOn ? color : Color.secondary)
                        .frame(width: 14 * scale, height: 14 * scale)
                } else {
                    RoundedRectangle(cornerRadius: 3.5)
                        .fill(configuration.isOn ? color : Color.clear)
                        .overlay {
                            RoundedRectangle(cornerRadius: 3.5)
                                .strokeBorder(color, lineWidth: 1.5)
                        }
                        .overlay {
                            if configuration.isOn {
                                Image(systemName: "checkmark")
                                    .scaledFont(size: 9, weight: .bold)
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 14 * scale, height: 14 * scale)
                }
                configuration.label
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .opacity(isEnabled ? 1 : 0.45)
        .accessibilityValue(configuration.isOn ? "On" : "Off")
    }
}

/// A priority calendar ("Do first", …). Its switch hides the calendar's events
/// and notes with that priority. Drop a note here to make it an event in this
/// calendar, or an event to move it here; drag the row onto a note or event to
/// give it this priority.
struct PriorityCalendarRow: View {
    @EnvironmentObject var store: Store
    let source: SourceInfo
    let priority: NotePriority

    var body: some View {
        SourceToggle(source: source)
            // Highlight drawn outside the row so the checkbox lines up with
            // the other calendars.
            .dropHighlight(store.dropTargetPriority == priority, outset: 3)
            .help("Drop a note or event here to put it in “\(priority.title)”. Drag this onto a note or event to give it this priority.")
            .onDrag {
                store.draggedItemID = nil
                return NSItemProvider(object: Store.dragPayload(for: priority) as NSString)
            }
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
                .scaledFont(.secondary)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button("Open System Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .scaledFont(.secondary)
        }
    }
}
