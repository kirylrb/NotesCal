import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var focusTimer: FocusTimer
    @EnvironmentObject var textAppearance: TextAppearance

    var body: some View {
        // Toolbar items sit in the column they belong to, so a narrow window
        // doesn't pile them all into the trailing end over the "Timeline" title.
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } content: {
            TimelineList()
                .toolbarSeparator()
                .navigationSplitViewColumnWidth(min: 320, ideal: 400)
                .toolbar { TimelineToolbar() }
        } detail: {
            DetailView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbarBand()
                .toolbarSeparator()
                .navigationSplitViewColumnWidth(min: 390, ideal: 420)
                .toolbar { DetailToolbar() }
        }
        .navigationTitle("Timeline")
        .searchable(text: $store.search, placement: .toolbar, prompt: "Search")
        .confirmationDialog(
            store.itemPendingDelete.map { "Delete “\($0.title)”?" } ?? "Delete?",
            isPresented: Binding(
                get: { store.itemPendingDelete != nil },
                set: { if !$0 { store.itemPendingDelete = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("Delete", role: .destructive) {
                if let item = store.itemPendingDelete {
                    store.performDelete(item)
                }
            }
            Button("Cancel", role: .cancel) {
                store.itemPendingDelete = nil
            }
        } message: {
            if let item = store.itemPendingDelete {
                Text(item.kind.deleteMessage)
            }
        }
    }
}

/// Timeline column: the date range and New.
private struct TimelineToolbar: ToolbarContent {
    @EnvironmentObject var store: Store

    var body: some ToolbarContent {
        ToolbarItemGroup {
            Picker("Range", selection: $store.range) {
                ForEach(Store.Range.allCases) { Text($0.rawValue).tag($0) }
            }
            .pickerStyle(.menu)
            .help("Date range")

            Menu {
                Button {
                    store.newEventInCalendar()
                } label: {
                    Label("New Event", systemImage: "calendar.badge.plus")
                }
                Button {
                    store.newReminderInReminders()
                } label: {
                    Label("New Reminder", systemImage: "checklist")
                }
                Button {
                    store.newNoteInNotes()
                } label: {
                    Label("New Note", systemImage: "note.text.badge.plus")
                }
            } label: {
                Label("New", systemImage: "plus")
            }
        }
    }
}

/// Detail column: focus timer and Refresh (search follows them).
private struct DetailToolbar: ToolbarContent {
    @EnvironmentObject var store: Store
    @EnvironmentObject var focusTimer: FocusTimer

    var body: some ToolbarContent {
        ToolbarItemGroup {
            Button {
                focusTimer.toggle()
            } label: {
                HStack(spacing: 4) {
                    Text("🍅")
                        .font(.body)
                    if focusTimer.isRunning {
                        Text(focusTimer.label)
                            .font(.body.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .help(focusTimer.isRunning
                  ? "Cancel focus timer (\(focusTimer.label) left)"
                  : "Start focus timer")
            .accessibilityLabel(focusTimer.isRunning
                                ? "Cancel focus timer, \(focusTimer.label) remaining"
                                : "Start focus timer")

            Button {
                Task { await store.refresh() }
            } label: {
                Label("Refresh", systemImage: "arrow.clockwise")
            }
            .disabled(store.isLoading)
        }
    }
}
