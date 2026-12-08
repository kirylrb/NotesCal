import SwiftUI

@main
struct NotesCalApp: App {
    @StateObject private var store = Store()
    @StateObject private var focusTimer = FocusTimer()
    @StateObject private var textAppearance = TextAppearance()

    init() {
        // The single window can't have tabs either: drops the tab bar and the
        // Show Tab Bar / Show All Tabs / Merge All Windows menu items.
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    var body: some Scene {
        // One main window (no File → New Window, no tabs); the Window menu
        // brings it back after it's closed.
        Window("NotesCal", id: "main") {
            ContentView()
                .environmentObject(store)
                .environmentObject(focusTimer)
                .environmentObject(textAppearance)
                .textScale(textAppearance)
                .frame(minWidth: 980, minHeight: 600)
                .task { await store.refresh() }
                .task {
                    if Store.isUITest { await Self.comeToFront() }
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
                .textScale(textAppearance)
        }
    }

    /// UI tests run the bare executable (no app bundle), which macOS starts as
    /// a background process that never becomes active, and drags only start in
    /// the active app. Make it a regular app and bring it to the front, retrying
    /// for a few seconds while the window appears.
    @MainActor
    private static func comeToFront() async {
        NSApp.setActivationPolicy(.regular)
        for _ in 0..<20 where !NSApp.isActive {
            NSApp.activate()
            NSApp.windows.first { $0.canBecomeMain }?.makeKeyAndOrderFront(nil)
            try? await Task.sleep(for: .milliseconds(250))
        }
        DragTrace.note("app active: \(NSApp.isActive)")
    }
}
