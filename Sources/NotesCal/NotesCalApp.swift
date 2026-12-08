import SwiftUI

@main
struct NotesCalApp: App {
    @StateObject private var store = Store()
    @StateObject private var focusTimer = FocusTimer()
    @StateObject private var textAppearance = TextAppearance()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(store)
                .environmentObject(focusTimer)
                .environmentObject(textAppearance)
                .frame(minWidth: 980, minHeight: 600)
                .task { await store.refresh() }
                .onAppear {
                    // UI tests run the bare executable, which macOS doesn't bring
                    // to the front; drags only start in the active app.
                    if Store.isUITest { NSApp.activate() }
                }
        }
        .commands {
            CommandGroup(after: .newItem) {
                Button("Refresh") { Task { await store.refresh() } }
                    .keyboardShortcut("r", modifiers: .command)
            }
            CommandGroup(after: .textEditing) {
                Button("Actual Size") { textAppearance.reset() }
                    .keyboardShortcut("0", modifiers: .command)
                Button("Bigger") { textAppearance.increase() }
                    .keyboardShortcut("+", modifiers: .command)
                Button("Smaller") { textAppearance.decrease() }
                    .keyboardShortcut("-", modifiers: .command)
            }
        }

        Settings {
            FocusTimerSettingsView()
                .environmentObject(focusTimer)
                .environmentObject(store)
        }
    }
}
