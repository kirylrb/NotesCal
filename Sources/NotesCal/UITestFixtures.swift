import Foundation

/// Deterministic timeline content for UI tests (Store.isUITest). Dates are
/// relative to today so the fixtures always fall inside the default range.
enum UITestFixtures {
    static let folder = "UI Tests"

    static func notes(today: Date, calendar cal: Calendar) -> [TimelineItem] {
        let start = cal.startOfDay(for: today)
        func at(dayOffset: Int, hour: Int) -> Date {
            let day = cal.date(byAdding: .day, value: dayOffset, to: start)!
            return cal.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        }
        func note(_ id: String, _ title: String, _ date: Date) -> TimelineItem {
            TimelineItem(id: TimelineItem.noteID(id), kind: .note, sourceID: id, title: title, date: date,
                         container: folder, color: .notesFolder, detailText: "Fixture note for UI tests.")
        }
        return [
            note("ui-a", "UI Test Note A", at(dayOffset: 0, hour: 10)),
            note("ui-b", "UI Test Note B", at(dayOffset: 2, hour: 11)),
            note("ui-c", "UI Test Note C", at(dayOffset: 3, hour: 9)),
        ]
    }
}
