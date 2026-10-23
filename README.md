# NotesCal

A native SwiftUI macOS app that shows Apple Calendar events and Apple Notes in one timeline.

## Build and run

Targets macOS 27 Golden Gate on Apple silicon. Needs the macOS 27 SDK (Xcode or the matching Command Line Tools).

    chmod +x build.sh
    ./build.sh --run

Optional Developer ID / distribution identity:

    export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
    ./build.sh

On first launch macOS asks for permissions as needed:

- **Calendars** — EventKit (timeline + create / edit / delete events).
- **Automation → Notes** — AppleScript to list, open, create, edit, and delete notes.
- **Notifications** — only when you start the focus timer.

If you miss a prompt, enable it in System Settings → Privacy & Security.
To reset Apple Events prompts: `tccutil reset AppleEvents com.example.NotesCal`  
(after you change the bundle ID, use that ID instead).

## What it does

- One timeline grouped by day. Events by start time, notes by last-modified time.
- **All notes** view: every note regardless of date, by folder, sort by recent or title.
- Filters, calendar/folder toggles, date ranges (including year), search.
- **Todos**: mark notes done locally; hide completed in the sidebar.
- **Edit / create / delete** events (EventKit) and notes (Notes AppleScript).
- **Focus timer**: 🍅 next to the date range starts a focus timer; duration, sound, and sound repeats are in **Settings…** (⌘,). Selecting a sound previews it.
- Related notes/events by title overlap; “Open in Notes / Calendar”.

## Privacy (on-device)

Calendar and note content are accessed only on your Mac. The app does not upload that data. Preferences (completed notes, hide-completed) use `UserDefaults` in the app container. See [PRIVACY.md](PRIVACY.md) for a hostable privacy policy template.

## Distribution

| Path | Calendar + Notes | Notes |
| --- | --- | --- |
| **Developer ID + notarization** (recommended for full app) | Yes | Yes (sandbox + Notes temporary exception + user Automation grant) |
| **Mac App Store** | Calendar: yes | **High rejection risk** — Apple often disallows temporary Apple-event exceptions to system Notes; no public Notes read API |

This project is prepared for **direct distribution** while keeping full Notes functionality:

- App Sandbox enabled
- Calendar entitlement
- Automation + temporary exception for `com.apple.Notes`
- Accurate privacy usage strings
- `PrivacyInfo.xcprivacy` (UserDefaults CA92.1)
- Hardened Runtime in `build.sh`
- Privacy policy template

**Still required from you before shipping:** real bundle ID, Apple Developer account signing, notarization (or MAS archive without Notes), privacy policy URL, screenshots / listing, and testing on target macOS.

## How the data is read

| Source | API |
| --- | --- |
| Calendar | EventKit (`EKEventStore`) |
| Notes | Notes.app AppleScript via `NSAppleScript` (no public Notes framework) |

## Known limitations

- Notes AppleScript can be slow on very large libraries; bodies load when selected.
- Password-protected notes cannot be read.
- Search does not include note bodies.
- “Recently Deleted” is skipped (English folder name).
- Multi-day events appear on their start day only.
- “Open in Calendar” via `ical://` is best effort.

## Project layout

| Area | Files |
| --- | --- |
| App entry | `NotesCalApp.swift` |
| State | `Store.swift`, `FocusTimer.swift`, `TextAppearance.swift` |
| Services | `CalendarService.swift`, `NotesService.swift` |
| Models | `Models.swift` |
| Views | `ContentView.swift`, `SidebarViews.swift`, `TimelineViews.swift`, `DetailViews.swift`, `EditSheets.swift`, `SettingsViews.swift`, `NoteImageViews.swift`, `ViewHelpers.swift` |

**Text size:** ⌘+ / ⌘- / ⌘0 (View menu). Applies to note bodies, event notes, and list titles.
