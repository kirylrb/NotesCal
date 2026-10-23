import SwiftUI

// MARK: - Shared list chrome

/// Empty-state overlay used by All / Timeline / Notes lists.
struct ListEmptyOverlay: View {
    let isEmpty: Bool
    let search: String
    let title: String
    let systemImage: String
    let emptyDescription: String

    var body: some View {
        if isEmpty {
            if search.isEmpty {
                ContentUnavailableView(
                    title,
                    systemImage: systemImage,
                    description: Text(emptyDescription)
                )
            } else {
                ContentUnavailableView.search(text: search)
            }
        }
    }
}

/// Cancel + primary Save bar used by create/edit sheets.
struct SheetActionBar: View {
    let busy: Bool
    let saveEnabled: Bool
    let onCancel: () -> Void
    let onSave: () -> Void

    var body: some View {
        HStack {
            Button("Cancel", action: onCancel)
                .keyboardShortcut(.cancelAction)
            Spacer()
            Button("Save", action: onSave)
                .keyboardShortcut(.defaultAction)
                .disabled(busy || !saveEnabled)
                .buttonStyle(.glassProminent)
        }
        .padding()
    }
}

extension String {
    /// Trimmed; `nil` when empty after trimming.
    var nilIfBlank: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
