import SwiftUI

enum ItemKind: String, Hashable {
    case event, note
}

/// One row in the unified timeline: either a calendar event or a note.
/// For events `date` is the start time; for notes it is the last-modified time.
struct TimelineItem: Identifiable, Hashable {
    let id: String            // "event:<id>@<start>" or "note:<id>"
    let kind: ItemKind
    let sourceID: String      // EKEvent.eventIdentifier or Notes note id
    let title: String
    let date: Date
    var endDate: Date? = nil
    var isAllDay = false
    var container: String     // calendar name or notes folder name
    var color: Color
    var location: String? = nil
    var detailText: String? = nil
    var url: URL? = nil

    static func == (l: TimelineItem, r: TimelineItem) -> Bool { l.id == r.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

/// A calendar or notes folder shown as a toggle in the sidebar.
struct SourceInfo: Identifiable, Hashable {
    let key: String           // "cal:Work" or "folder:Notes"
    let name: String
    let color: Color
    var id: String { key }
}

struct FolderSection: Identifiable {
    let name: String
    var items: [TimelineItem]
    var id: String { name }
}

struct DaySection: Identifiable {
    let day: Date
    var items: [TimelineItem]
    var id: Date { day }
}

/// Sidebar selection value meaning "every folder" in the All notes view.
let allFoldersTag = "__all_folders__"

/// One piece of note body content in document order (text or image).
enum NoteBlock: Identifiable, Hashable {
    case text(String)
    case image(URL)

    var id: String {
        switch self {
        case .text(let s): return "t:\(s.hashValue)"
        case .image(let u): return "i:\(u.path)"
        }
    }
}

