# NotesCal

A native SwiftUI macOS app that shows Apple Calendar events and Apple Notes in one timeline.

## Build and run (this Mac)

Targets macOS 27 Golden Gate on Apple silicon. Needs the macOS 27 SDK (Xcode or the matching Command Line Tools).

```bash
chmod +x build.sh
./build.sh --run
```

The default build uses an **ad-hoc signature** (`codesign -s -`). No Apple Developer account is required. The app runs on the machine that built it.

Optional Developer ID / distribution identity (paid Apple Developer Program):

```bash
export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
./build.sh
# then notarize with notarytool / altool as usual
```

On first launch macOS asks for permissions as needed:

- **Calendars** — EventKit (timeline + create / move / delete events).
- **Reminders** — EventKit (reminders with a due date in the timeline; move / delete).
- **Automation → Notes** — AppleScript to list, open, create, and delete notes (edit existing notes in the Notes app).
- **Notifications** — only when you start the focus timer.

If you miss a prompt, enable it in **System Settings → Privacy & Security**.  
To reset Apple Events prompts:

```bash
tccutil reset AppleEvents com.example.NotesCal
```

(after you change the bundle ID, use that ID instead).

---

## Run on another Mac (no Developer account)

Ad-hoc signed apps are blocked by Gatekeeper when they leave the build machine. There is no free notarization path, so use one of the two workarounds below.

### Option A — Give the recipient the pre-built `.app` (quickest for demos)

1. Copy `build/NotesCal.app` (or a zip of it) to the other Mac.
2. In Terminal on the **target** Mac:

   ```bash
   xattr -cr /path/to/NotesCal.app
   ```

   This removes the `com.apple.quarantine` flag that Gatekeeper uses to reject downloaded/copied apps.

3. **Do not double-click the first time.**  
   Right-click (or Control-click) the app → **Open**.  
   Confirm the dialog.  
   If macOS still blocks it, open **System Settings → Privacy & Security**, scroll to the message about NotesCal, and click **Open Anyway**.

4. Grant Calendar and Automation permissions when the app asks.

The app is still signed (ad-hoc + Hardened Runtime + the same entitlements). After the quarantine flag is cleared and the user has explicitly allowed it once, subsequent launches work normally.

### Option B — Build from source on the target Mac (most reliable)

```bash
# on the other Mac
git clone <your-repo>   # or copy the whole project folder
cd NotesCal
chmod +x build.sh
./build.sh --run
```

Because the binary is built and ad-hoc-signed **on that machine**, Gatekeeper treats it as a local development build and it runs without the quarantine dance.

---

## What it does

- One timeline grouped by day. Events by start time, notes by last-modified time.
- **Reminders** with a due date appear on their day with a bell in their list's color (check them off in Reminders; done ones are dimmed). Drag to another day to change the due date, delete, or open in Reminders. Sidebar has a toggle per reminder list.
- Filters: calendar, priority, reminder-list and notes-folder toggles, date ranges (including year), search. Toggles, the date range and hide-completed are kept between launches.
- **Priorities**: four local calendars (Do first, Schedule, Delegate, Avoid) are created at launch. Setting a note's priority (menu, or drag and drop between a note and a priority calendar in the sidebar) turns it into an all-day event in that calendar and marks the note done. Events get a priority the same ways (the **Priority** menu in the event's detail view, or drag and drop): the event moves to that priority's calendar, a repeating event with all its occurrences.
- **Todos**: mark notes done locally; hide completed in the sidebar.
- **Convert** any event, reminder or note into one of the other two (**Convert** button in the detail view, or right-click a row). The original is removed (for a repeating event, just that occurrence), and so are copies NotesCal made of it, so nothing is left twice: a note made with *New note for this event* is folded into the new item (its text is kept), and the event a note became by setting its priority is removed. Title, text, date and time (all-day or not, end), location, link, alarms, repeat rules, priority and done state carry over where the target can hold them. A note made this way gets a When/Where/Calendar header, lands on the item's day, and remembers the time and options locally, so converting it back restores them. Note images don't carry over.
- **New Event** (toolbar **+**) makes an hour-long "New Event" from the next half hour in the default calendar and opens it in Calendar to fill in. **Delete** events (EventKit); drag an event to another day to move it. To edit one, use **Open in Calendar**.
- **New Reminder** (toolbar **+**) makes "New Reminder" due today in the default list and opens it in Reminders to fill in.
- **New Note** (toolbar **+**) makes an empty note and shows it in Notes. **Delete** notes; edit them with **Open in Notes** (no in-app editor). Drag a note to another day to show it there (stored in NotesCal only, since Notes' edit date is read-only).
- **Focus timer**: 🍅 next to the date range starts a focus timer; duration, sound, and sound repeats are in **Settings…** (⌘,). Selecting a sound previews it.
- Related notes/events by title overlap; “Open in Notes / Calendar”.

## Privacy (on-device)

Calendar and note content are accessed only on your Mac. The app does not upload that data. Preferences (completed notes, hide-completed) and a cache of the notes list (titles, folders and dates, no note text, so notes show at launch before Notes answers) use `UserDefaults` in the app container. See [PRIVACY.md](PRIVACY.md) for a hostable privacy policy template.

## Distribution

| Path | Calendar + Notes | Notes |
| --- | --- | --- |
| **Ad-hoc + Gatekeeper bypass** (this repo’s default, free) | Yes | Yes (sandbox + Notes temporary exception + user Automation grant) |
| **Developer ID + notarization** (recommended for public download) | Yes | Yes |
| **Mac App Store** | Calendar: yes | **High rejection risk** — Apple often disallows temporary Apple-event exceptions to system Notes; no public Notes read API |

This project is prepared for **direct distribution** while keeping full Notes functionality:

- App Sandbox enabled
- Calendar entitlement
- Automation + temporary exception for `com.apple.Notes`
- Accurate privacy usage strings
- `PrivacyInfo.xcprivacy` (UserDefaults CA92.1)
- Hardened Runtime in `build.sh`
- Privacy policy template

**Still required from you before shipping a notarized build:** real bundle ID, Apple Developer account signing, notarization, privacy policy URL, screenshots / listing, and testing on target macOS.

### Why ad-hoc alone is not enough for other Macs

macOS Gatekeeper requires either:

- a **Developer ID** signature + successful **notarization**, or  
- the user to explicitly clear quarantine (`xattr -cr`) and approve the app once.

There is no free Apple service that notarizes ad-hoc binaries. That is why the README documents the two free workarounds above.

## How the data is read

| Source | API |
| --- | --- |
| Calendar | EventKit (`EKEventStore`) |
| Reminders | EventKit, same store (`ReminderService.swift`) |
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
| Models | `Models.swift`, `TimelineLogic.swift` (pure date/order/drag rules, unit-tested), `Conversion.swift` (event/reminder/note conversion rules, unit-tested) |
| Views | `ContentView.swift`, `SidebarViews.swift`, `TimelineViews.swift`, `DetailViews.swift`, `SettingsViews.swift`, `NoteImageViews.swift`, `ViewHelpers.swift` |

**Text size:** ⌘+ / ⌘- / ⌘0 (View menu). Applies to note bodies, event notes, and list titles.

## Tests

Unit tests for the timeline logic live in `Tests/NotesCalTests` (Swift Testing) and run on GitHub Actions for every push and pull request to `main` (`.github/workflows/swift.yml`, on the `xcode-27` runner for the macOS 27 SDK). The local build (`build.sh`, the commit hooks) doesn't run them; run `swift test` yourself if you want to.

UI tests for drag and drop live in `UITests/` and run in the same workflow after the unit tests. `UITests/run-ui-tests.sh` builds the app, launches it with `NOTESCAL_UI_TEST=1` (three fixture notes, no Calendar/Notes/Reminders access, settings in a throwaway `NotesCal.UITests` defaults domain), finds rows and day headers by accessibility identifier (`timeline.row.<yyyy-MM-dd>.<title>`, `timeline.day.<yyyy-MM-dd>`) and drags with real mouse events, then checks which day each note ended up under. To run them locally, give your terminal Accessibility permission (System Settings → Privacy & Security → Accessibility) and keep your hands off the mouse for ~20 seconds.
