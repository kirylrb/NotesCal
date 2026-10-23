import SwiftUI
import AppKit

struct ContentView: View {
    @EnvironmentObject var store: Store
    @EnvironmentObject var focusTimer: FocusTimer
    @EnvironmentObject var textAppearance: TextAppearance

    var body: some View {
        NavigationSplitView {
            SidebarView()
                .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } content: {
            Group {
                switch store.scope {
                case .timeline:
                    TimelineList()
                case .notes:
                    AllNotesList()
                }
            }
            .navigationSplitViewColumnWidth(min: 320, ideal: 400)
        } detail: {
            DetailView()
        }
        .navigationTitle(store.scope.windowTitle)
        .searchable(
            text: $store.search,
            prompt: store.scope.showsMixedList ? "Search events and notes" : "Search notes"
        )
        .toolbar {
            ToolbarItemGroup {
                if store.scope.showsMixedList {
                    Picker("Range", selection: $store.range) {
                        ForEach(Store.Range.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                } else {
                    Picker("Sort", selection: $store.noteSort) {
                        ForEach(Store.NoteSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.menu)
                }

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

                Menu {
                    Button {
                        store.showingNewEvent = true
                    } label: {
                        Label("New Event", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        store.showingNewNote = true
                    } label: {
                        Label("New Note", systemImage: "note.text.badge.plus")
                    }
                } label: {
                    Label("New", systemImage: "plus")
                }

                Button {
                    Task { await store.refresh() }
                } label: {
                    Label("Refresh", systemImage: "arrow.clockwise")
                }
                .disabled(store.isLoading)
            }
        }
        .sheet(item: $store.eventBeingEdited) { item in
            EditEventSheet(item: item).environmentObject(store)
        }
        .sheet(item: $store.noteBeingEdited) { item in
            EditNoteSheet(item: item).environmentObject(store)
        }
        .sheet(isPresented: $store.showingNewEvent) {
            NewEventSheet().environmentObject(store)
        }
        .sheet(isPresented: $store.showingNewNote) {
            NewNoteSheet().environmentObject(store)
        }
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
                    Task {
                        do {
                            try await store.deleteItem(item)
                        } catch {
                            if item.kind == .event {
                                store.calendarIssue = error.localizedDescription
                            } else {
                                store.notesIssue = error.localizedDescription
                            }
                        }
                    }
                }
            }
            Button("Cancel", role: .cancel) {
                store.itemPendingDelete = nil
            }
        } message: {
            if let item = store.itemPendingDelete {
                Text(item.kind == .event
                     ? "This removes the event from Calendar."
                     : "This deletes the note from Notes.")
            }
        }
    }
}
