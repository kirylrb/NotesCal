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
        List(selection: folderBinding) {
            Section("View") {
                Picker("View", selection: $store.scope) {
                    ForEach(Store.Scope.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
            }

            if store.scope == .timeline {
                Section("Show") {
                    Picker("Show", selection: $store.filter) {
                        ForEach(Store.Filter.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                }
            }

            if let issue = store.calendarIssue {
                IssueView(text: issue, pane: "Privacy_Calendars")
            }
            if let issue = store.notesIssue {
                IssueView(text: issue, pane: "Privacy_Automation")
            }

            Section("Todos") {
                Toggle("Hide completed notes", isOn: $store.hideCompleted)
                if !store.completedNoteIDs.isEmpty {
                    Text("\(store.completedNoteIDs.count) marked done")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if store.scope == .timeline {
                Section("Calendars") {
                    ForEach(store.calendarSources) { SourceToggle(source: $0) }
                }
            }
            switch store.scope {
            case .timeline:
                // Timeline: folders are show/hide filters.
                Section("Note folders") {
                    ForEach(store.noteSources) { SourceToggle(source: $0) }
                }
            case .allNotes:
                // All notes: pick one folder to look at.
                Section("Folders") {
                    Label("All notes", systemImage: "tray.full")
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
                Circle().fill(source.color).frame(width: 9, height: 9)
                Text(source.name).lineLimit(1)
            }
        }
    }
}

struct IssueView: View {
    let text: String
    let pane: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(text, systemImage: "exclamationmark.triangle.fill")
                .font(.callout)
                .foregroundStyle(.orange)
            Button("Open Privacy Settings") {
                if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                    NSWorkspace.shared.open(url)
                }
            }
            .buttonStyle(.glass)
        }
        .padding(.vertical, 4)
    }
}

