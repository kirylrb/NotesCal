# NotesCal

**Your calendar, reminders and notes in one timeline.**

NotesCal is a small Mac app that puts your Apple Calendar events, Reminders and Apple Notes side by side, day by day. Instead of switching between three apps to see what's going on, you see it all in one list.

**Why you might like it**

- **Everything in one place.** Events, reminders and notes, grouped by day, with today highlighted.
- **Works with the apps you already use.** Nothing to import or sync. NotesCal reads Calendar, Reminders and Notes directly and changes them for you.
- **Plan by dragging.** Drag anything to another day to move it.
- **Simple priorities.** Sort notes and events into *Do first*, *Schedule*, *Delegate* and *Avoid*.
- **Convert between them.** Turn an event, reminder or note into either of the other two, keeping its text, time and options.
- **Private.** Everything stays on your Mac. Nothing is uploaded anywhere.
- **Native and light.** A real Mac app that looks and feels like Calendar and Notes.

---

## Installation

You need **macOS 14 Sonoma (14.7.6) or later**, on an Apple silicon or Intel Mac.

Open **Terminal** and paste this line:

```bash
curl -fsSL https://raw.githubusercontent.com/kirylrb/NotesCal/main/install.sh | bash
```

It downloads the latest release into **Applications** and opens it. Run the same line again to update.

NotesCal isn't signed with a paid Apple developer certificate. macOS blocks such apps when a browser downloads them, but not when the Terminal does, so this way it opens with no warnings. [`install.sh`](install.sh) is short; read it first if you like. If NotesCal still won't open, see [Running it on another Mac](#running-it-on-another-mac).

### Or build it yourself

It takes a few minutes and you only need the Terminal app.

1. **Install Apple's developer tools** (free). Open **Terminal** and run:

   ```bash
   xcode-select --install
   ```

   Click **Install** in the window that appears and wait until it finishes. If it says the tools are already installed, go on.

2. **Download NotesCal and build it:**

   ```bash
   git clone https://github.com/kirylrb/NotesCal.git
   cd NotesCal
   ./build.sh --run
   ```

   NotesCal opens when the build is done.

3. **Move it to Applications** (optional), so you can open it from Launchpad or Spotlight like any other app:

   ```bash
   mv build/NotesCal.app /Applications/
   ```

4. **Allow access.** The first time, macOS asks whether NotesCal may use your **Calendars**, **Reminders** and **Notes**. Click **Allow** for each. The focus timer asks for **Notifications** the first time you start it.

   Missed a prompt? Open **System Settings → Privacy & Security** and switch NotesCal on under **Calendars**, **Reminders** or **Automation → Notes**. NotesCal also shows a button in its sidebar that takes you there.

**To update** later, run this in the NotesCal folder:

```bash
git pull
./build.sh --run
```

Want to give NotesCal to a friend? See [Running it on another Mac](#running-it-on-another-mac).

---

## Features

### The timeline

- **One list, grouped by day:** events at their start time, reminders on their due date, notes on the day you last edited them. Within a day, items are grouped by priority (Do first, Schedule, Delegate, Avoid), then all-day items come first, then the rest by time. Reminders, and events outside the priority calendars, count as Schedule.
- **Today stands out** with a soft highlight, and the list scrolls to it.
- **Date ranges:** today, a week or month either side, past or next 30 days, this year, all time and more.
- **Search** across titles, places, calendar and folder names, and the notes attached to events and reminders.
- **Filters in the sidebar:** switch any calendar, reminder list or notes folder on or off (smart folders included). Your choices are remembered when you quit.
- **Hide done items** to keep the list short: switch **Completed** off under **Show** in the sidebar to hide notes marked done, checked-off reminders and events that have ended.
- **Stays up to date:** Calendar and Reminders changes show up at once. Notes is checked every 5 minutes by default; choose another interval, or Manually, under **Settings → Updates** (⌘,). Checks pause while NotesCal is hidden or covered, and catch up when you come back.

### Creating and changing things

- **New Event, New Reminder, New Note** from the **+** button. NotesCal creates the item and opens it in Calendar, Reminders or Notes for you to fill in.
- **Drag to another day** to move an event, change a reminder's due date or show a note on a different day.
- **Open in Calendar / Reminders / Notes** to edit anything in its own app.
- **Delete** anything. Items that are already done are deleted right away; anything else asks first.
- **Mark notes done** with the round checkbox.
- **New note for this event:** starts a note with the event's time, place and calendar already filled in.

### Priorities

- Four priority calendars are created for you: **Do first**, **Schedule**, **Delegate** and **Avoid**.
- Give a **note** a priority and it goes on your calendar as an all-day event in that priority's calendar.
- Give an **event** a priority and it moves into that priority's calendar.
- Set a priority from the **Priority** menu, by dragging an item onto a priority calendar in the sidebar, or by dragging a priority calendar onto an item.

### Convert anything

- Turn an **event, reminder or note into either of the other two**: right-click it, or use the **Convert** button. The title, text, date and time, place, link, alerts, repeats, priority and done state come along wherever they fit, and the original is removed so nothing shows up twice.

### And also

- **Focus timer 🍅:** click the tomato in the toolbar to start a focus session. Choose its length and sound in **Settings** (⌘,).
- **Text size:** make all text bigger or smaller with ⌘+ and ⌘−, and back to normal with ⌘0.
- **Related items:** an event shows notes with a similar title, and a note shows similar events.
- **Notes keep their layout:** headings, bold and italic, lists, tables, monospaced text and links show as they do in Notes, with pictures in place.

---

## Good to know

- **Editing happens in Apple's apps.** NotesCal shows your notes, events and reminders and can create, move, convert and delete them, but to change the text you use **Open in Notes / Calendar / Reminders**.
- **Moving a note to another day** only changes where NotesCal shows it. Notes itself always keeps the real edit date.
- **Search doesn't look inside note text.**
- **Locked (password-protected) notes** can't be read.
- **Events that span several days** appear on their first day only.
- **Recently Deleted** notes are skipped. This only works when your Mac is set to English.
- With a very large Notes library, opening a note can take a moment, because its text loads only when you select it.

## Privacy

Everything stays on your Mac. NotesCal reads and changes your calendar, reminders and notes only on your computer and sends nothing anywhere. It keeps a few settings on your Mac: your filters, which notes you marked done, and a list of note titles so they appear quickly at launch. See [PRIVACY.md](PRIVACY.md) for details.

---

## Running it on another Mac

A copy you built yourself is only trusted on your own Mac. You don't need a paid Apple Developer account to share it; try these in order on the other Mac:

**1. The install line (easiest).** Paste the line from [Installation](#installation) into Terminal. Files the Terminal downloads aren't marked as downloaded, so macOS doesn't block them. If the app still doesn't start, the script signs it again on that Mac, and if that fails too it builds NotesCal there from the source code (option 2) by itself. Only when all of that fails does it open **Privacy & Security** for you to click **Open Anyway**; press Return in Terminal afterwards and it starts NotesCal for you.

**2. Build it on that Mac.** macOS never blocks an app built on the Mac it runs on. This line installs Apple's free developer tools if they're missing (run it again once they're installed), then downloads the source, builds it and installs it:

```bash
curl -fsSL https://raw.githubusercontent.com/kirylrb/NotesCal/main/install.sh | bash -s -- --source
```

**3. Send the app itself** (if they'd rather not use the install line):

1. Run `./build.sh --dist` and send `build/NotesCal.zip`. It runs on Apple silicon and Intel Macs. Send the zip rather than the app: some cloud drives and chat apps break an app that isn't zipped.
2. On that Mac, unzip it and move **NotesCal.app** to **Applications** first. Then type `xattr -cr ` (with the space) in Terminal, drag **NotesCal.app** from Applications into the Terminal window and press Return. Dragging fills in the path, quotes and all:

   ```bash
   xattr -cr /Applications/NotesCal.app
   ```

3. Open the app.

**If macOS still says it can't open NotesCal:**

- *"Apple could not verify NotesCal is free of malware"* or *"can't be opened because it is from an unidentified developer"*: click **Done** (not Move to Trash), open **System Settings → Privacy & Security**, scroll down to the message about NotesCal and click **Open Anyway**, then enter your password. The button shows for about an hour after the blocked attempt. Right-click → Open no longer gets past the block on macOS 15 and later.
- *"NotesCal is damaged and can't be opened"*: the download was changed on the way, or still carries the download mark. Run the `xattr -cr` line from step 3.2, or use option 2.
- *Nothing happens, or it quits at once*: check that the Mac has macOS 14 or later (Apple menu → About This Mac), then use option 2.

**Resetting the Notes permission.** If NotesCal stops being able to read Notes, reset its permission and allow it again when asked:

```bash
tccutil reset AppleEvents com.example.NotesCal
```

---

## For developers

### Building

- `./build.sh` builds a release version into `build/NotesCal.app`; `./build.sh --run` also opens it.
- `./build.sh --dist` builds one app for Apple silicon and Intel and zips it into `build/NotesCal.zip`.
- **Releases:** push a version tag (`git tag v1.0.0 && git push origin v1.0.0`). `.github/workflows/release.yml` builds `NotesCal.zip` and publishes a GitHub release with it; `install.sh` always installs the latest one.
- The default signature is **ad hoc** (`codesign -s -`), so no Apple Developer account is needed. To sign with your own identity for notarized distribution:

  ```bash
  export CODESIGN_IDENTITY="Developer ID Application: Your Name (TEAMID)"
  ./build.sh
  # then notarize with notarytool as usual
  ```

- **Auto-reload while developing:** run `git config core.hooksPath .githooks`. After every commit, merge or rebase, `scripts/dev-reload.sh` rebuilds and restarts the app in the background (log: `build/reload.log`; skip it once with `NOTESCAL_NO_RELOAD=1`).
- **App icon:** edit `Resources/AppIcon.png`, then run `./scripts/make-icon.sh` to rebuild `Resources/AppIcon.icns`. It cuts the artwork to the standard app-icon shape and leaves out the 16 and 32 px sizes, so macOS 26+ doesn't shrink the icon into a gray square.

### How the data is read

| Source | How |
| --- | --- |
| Calendar | EventKit (`EKEventStore`) |
| Reminders | EventKit, the same store (`ReminderService.swift`) |
| Notes | Notes' AppleScript dictionary through `NSAppleScript` (Apple has no public Notes framework) |

### Project layout

| Area | Files |
| --- | --- |
| App entry | `NotesCalApp.swift` |
| State | `Store.swift`, `FocusTimer.swift`, `TextAppearance.swift` |
| Services | `CalendarService.swift`, `ReminderService.swift`, `NotesService.swift` |
| Models and rules | `Models.swift`, `TimelineLogic.swift` (dates, order, drag and drop, Notes folders; unit-tested), `Conversion.swift` (event/reminder/note conversion; unit-tested) |
| Views | `ContentView.swift`, `SidebarViews.swift`, `TimelineViews.swift`, `DetailViews.swift`, `SettingsViews.swift`, `NoteImageViews.swift`, `NoteRichText.swift`, `ViewHelpers.swift` |
| Test support | `UITestFixtures.swift` |

### Tests

- **Unit tests** live in `Tests/NotesCalTests` (Swift Testing). They run on GitHub Actions for every push and pull request to `main` (`.github/workflows/swift.yml`, on the `xcode-27` runner). The local build doesn't run them; run `swift test` yourself (it needs Xcode, not just the Command Line Tools).
- **UI tests** for drag and drop live in `UITests/` and run in the same workflow. `UITests/run-ui-tests.sh` builds the app and launches it with `NOTESCAL_UI_TEST=1`: three sample notes, no access to your Calendar, Reminders or Notes, and settings in a throwaway `NotesCal.UITests` domain. It drags rows with real mouse events and checks where they land. To run them locally, give your terminal Accessibility permission (**System Settings → Privacy & Security → Accessibility**) and keep your hands off the mouse for about 20 seconds.

### Distribution

| Path | Calendar and Reminders | Notes |
| --- | --- | --- |
| **Ad hoc + Gatekeeper bypass** (this repo's default, free) | Yes | Yes (sandbox, Notes temporary exception, user's Automation permission) |
| **Developer ID + notarization** (best for public download) | Yes | Yes |
| **Mac App Store** | Yes | **Likely rejected:** Apple usually refuses temporary Apple-event exceptions for Notes, and there's no public Notes API |

The project is set up for direct distribution with full Notes support: App Sandbox, the Calendars entitlement, Automation with a temporary exception for `com.apple.Notes`, privacy usage strings, `PrivacyInfo.xcprivacy` (UserDefaults CA92.1), Hardened Runtime and a privacy policy template.

Before shipping a notarized build you still need a real bundle ID (it's `com.example.NotesCal` now), Developer ID signing, notarization, a privacy policy URL, and testing on the target macOS.

**Why ad hoc isn't enough for other Macs:** Gatekeeper accepts an app from elsewhere only when it has a Developer ID signature and passed notarization, or when the user clears the quarantine flag (`xattr -cr`) and approves it once. Apple has no free notarization for ad hoc builds, hence the workarounds above. `install.sh` works because Gatekeeper checks only files carrying the quarantine flag, which browsers and chat apps add and `curl` doesn't.
