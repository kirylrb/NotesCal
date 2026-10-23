import SwiftUI

@main
struct NotesCalApp: App {
    @StateObject private var store = Store()
    @StateObject private var focusTimer = FocusTimer()

    var body: some Scene {
        WindowGroup("Notes + Calendar") {
            ContentView()
                .environmentObject(store)
                .environmentObject(focusTimer)
                .frame(minWidth: 980, minHeight: 600)
                .task { await store.refresh() }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh") { Task { await store.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
        }

        Settings {
            FocusTimerSettingsView()
                .environmentObject(focusTimer)
        }
    }
}
