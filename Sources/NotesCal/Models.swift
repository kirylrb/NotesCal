import SwiftUI

enum ItemKind: String, Hashable {
    case event, note, reminder

    var displayName: String {
        switch self {
        case .event: return "Event"
        case .note: return "Note"
        case .reminder: return "Reminder"
        }
    }

    /// Symbol for the kind itself (menus).
    var symbol: String {
        switch self {
        case .event: return "calendar"
        case .note: return "note.text"
        case .reminder: return "checklist"
        }
    }

    /// Symbol for the calendar, list or folder an item lives in (rows).
    var containerSymbol: String {
        switch self {
        case .event: return "calendar"
        case .reminder: return "list.bullet"
        case .note: return "note.text"
        }
    }

    /// What deleting an item of this kind does, for the confirmation dialog.
    var deleteMessage: String {
        switch self {
        case .event: return "This removes the event from Calendar."
        case .reminder: return "This deletes the reminder from Reminders."
        case .note: return "This deletes the note from Notes."
        }
    }
}

/// One row in the unified timeline: a calendar event, a note or a reminder.
/// `date` is the event's start, the note's last-modified time, or the reminder's due date.
struct TimelineItem: Identifiable, Hashable {
    let id: String            // see `eventID`, `reminderID`, `noteID`
    let kind: ItemKind
    let sourceID: String      // EKEvent.eventIdentifier or Notes note id
    let title: String
    var date: Date
    var endDate: Date? = nil
    var isAllDay = false
    /// Events only: part of a repeating series.
    var isRecurring = false
    /// Reminders only: checked off in Reminders.
    var isCompleted = false
    var container: String     // calendar name or notes folder name
    var color: Color
    var location: String? = nil
    var detailText: String? = nil
    var url: URL? = nil
    /// Notes only: the real modification date when the user moved the note to
    /// another day in NotesCal (then `date` is the local override).
    var originalDate: Date? = nil

    // Equality compares every field (synthesized). Reminders keep their id when
    // moved or checked off, so id-only equality let SwiftUI skip redrawing rows.
}

/// A calendar or notes folder shown as a toggle in the sidebar.
struct SourceInfo: Identifiable, Hashable {
    let key: String           // "cal:Work", "rem:Groceries", "folder:Notes" or "smart:Recipes"
    let name: String
    let color: Color
    var isSmartFolder = false
    var id: String { key }
}

/// One note as listed in one Notes folder (a note in a smart folder shows up
/// again under its real folder, its `container`).
struct NoteRow: Hashable, Codable {
    let id: String
    let title: String
    let modified: Date
    let folder: String
    let folderID: String
    let containerID: String
}

/// Notes (each once, in its real folder) plus smart folder name → note ids.
/// Codable so the last one can be shown at launch while Notes is read again.
struct NotesSnapshot: Codable, Equatable {
    var rows: [NoteRow]
    var smartFolders: [String: Set<String>]

    static let empty = NotesSnapshot(rows: [], smartFolders: [:])

    var notes: [TimelineItem] {
        rows.map { row in
            TimelineItem(
                id: TimelineItem.noteID(row.id),
                kind: .note,
                sourceID: row.id,
                title: row.title.isEmpty ? "Untitled note" : row.title,
                date: row.modified,
                container: row.folder,
                color: .yellow
            )
        }
    }
}

/// One bulk read of Notes: its folders with their note ids, and each note's
/// title and modification date.
struct NotesListing {
    struct Folder: Hashable {
        let id: String
        let name: String
        let noteIDs: [String]
    }

    var folders: [Folder]
    var titles: [String: String]
    var modified: [String: Date]
}

struct DaySection: Identifiable {
    let day: Date
    var items: [TimelineItem]
    var id: Date { day }
}

/// One piece of note body content in document order.
enum NoteBlock: Identifiable, Hashable {
    /// Plain text (a fallback when the note's HTML can't be read).
    case text(String)
    /// A run of the note's own HTML between images, shown with its layout:
    /// headings, bold and italic, lists, tables, monospaced text, links.
    case html(String)
    case image(URL)

    var id: String {
        switch self {
        case .text(let s): return "t:\(s.hashValue)"
        case .html(let s): return "h:\(s.hashValue)"
        case .image(let u): return "i:\(u.path)"
        }
    }
}

/// Eisenhower-style note priority (stored locally in UserDefaults).
enum NotePriority: Int, CaseIterable, Codable, Identifiable, Hashable {
    case doFirst = 0
    case schedule = 1
    case delegate = 2
    case avoid = 3

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .doFirst: return "Do first"
        case .schedule: return "Schedule"
        case .delegate: return "Delegate"
        case .avoid: return "Avoid"
        }
    }

    /// Apple-like system colors for list indicators.
    var color: Color {
        switch self {
        case .doFirst: return Color.green
        case .schedule: return Color.blue
        case .delegate: return Color.orange
        case .avoid: return Color.red
        }
    }
}

extension TimelineItem {
    /// Timeline ids. Recurring events share a source id, so events add their start.
    static func eventID(_ sourceID: String, start: Date) -> String {
        "event:\(sourceID)@\(start.timeIntervalSince1970)"
    }
    static func reminderID(_ sourceID: String) -> String { "reminder:\(sourceID)" }
    static func noteID(_ sourceID: String) -> String { "note:\(sourceID)" }

    /// Events only: true once the event's end (or start, if it has no end) is in the past.
    var hasEnded: Bool { hasEnded(at: Date()) }

    func hasEnded(at now: Date) -> Bool {
        kind == .event && (endDate ?? date) <= now
    }

    /// Copy with a different date (and the real one it replaces, for notes).
    func withDate(_ date: Date, originalDate: Date?) -> TimelineItem {
        var copy = self
        copy.date = date
        copy.originalDate = originalDate
        return copy
    }
}

extension Color {
    /// Notes folders in the sidebar: yellow softened a little toward white so
    /// checked boxes sit closer to the muted calendar colors.
    /// Blended in AppKit (`Color.mix` needs macOS 15) and resolved per
    /// appearance so it still follows light and dark mode.
    static let notesFolder = Color(nsColor: NSColor(name: nil) { appearance in
        var blended = NSColor.systemYellow
        appearance.performAsCurrentDrawingAppearance {
            blended = NSColor.systemYellow.blended(withFraction: 0.3, of: .white) ?? .systemYellow
        }
        return blended
    })
}
