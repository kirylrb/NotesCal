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
