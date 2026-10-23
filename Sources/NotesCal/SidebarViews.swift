import SwiftUI
import AppKit

// MARK: - Sidebar

struct SidebarView: View {
    @EnvironmentObject var store: Store

    private var folderBinding: Binding<String?> {
        Binding(
            get: { store.folderSelection },
            set: { if let value = $0 { store.folderSelection = value } }
        )
    }

    var body: some View {
        List(selection: store.scope == .notes ? folderBinding : .constant(nil)) {
            Section("View") {
                Picker("View", selection: $store.scope) {
                    ForEach(Store.Scope.allCases) { scope in
                        Text(scope.label(showIcon: store.showViewIcons)).tag(scope)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if let issue = store.calendarIssue {
                IssueView(text: issue, pane: "Privacy_Calendars")
            }
            if let issue = store.notesIssue {
                IssueView(text: issue, pane: "Privacy_Automation")
            }

            if store.scope.showsMixedList {
                // All + Timeline: calendars and note folders as visibility filters.
                Section("Calendars") {
                    ForEach(store.calendarSources) { SourceToggle(source: $0) }
                }
                Section("Notes") {
                    if store.scope == .timeline {
                        Toggle("All notes", isOn: Binding(
                            get: { !store.hideNotesInTimeline },
                            set: { store.hideNotesInTimeline = !$0 }
                        ))
                    }
                    ForEach(store.noteSources) { SourceToggle(source: $0) }
                        .disabled(store.scope == .timeline && store.hideNotesInTimeline)
                }
            } else {
                // Notes: folders as a folder browser (pick one or all).
                Section("Folders") {
                    Text(store.showViewIcons ? "📋 All folders" : "All folders")
                        .badge(store.notes.filter { !(store.hideCompleted && store.isNoteCompleted($0)) }.count)
                        .tag(allFoldersTag)
                    ForEach(store.noteSources) { source in
                        Label(source.name, systemImage: "folder")
                            .badge(store.notes.filter {
                                $0.container == source.name
                                    && !(store.hideCompleted && store.isNoteCompleted($0))
                            }.count)
                            .tag(source.name)
                    }
                }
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
