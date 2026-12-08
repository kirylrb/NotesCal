# NotesCal Privacy Policy

**Last updated:** 2026-10-23

NotesCal (“the app”) is a macOS productivity app that shows Apple Calendar events and Apple Notes in one timeline.

## Data the app accesses

| Data | Purpose | Stored where | Leaves your device? |
| --- | --- | --- | --- |
| Calendar events | Show, create, edit, and delete events in the timeline | System Calendar (EventKit) | No |
| Notes | Show, create, and delete notes next to events; open Notes to edit | System Notes (via Notes.app) | No |
| App preferences | “Completed” note marks, “hide completed”, sidebar filter toggles and date range | App sandbox container (`UserDefaults`) | No |
| Notes list cache | Note titles, folders and dates from the last read, shown at launch while Notes is read again (no note text) | App sandbox container (`UserDefaults`) | No |
| Notifications | Alert when a 25-minute focus timer ends | System notification center (local only) | No |

The app does **not** create an account, does **not** include analytics or advertising SDKs, and does **not** upload calendar or note content to any server operated by the developer.

## Permissions

- **Calendars** — requested so the app can read and write events through EventKit.
- **Automation → Notes** — requested so the app can talk to Notes.app.
- **Notifications** — requested only when you start a focus timer, so the app can notify you when the timer ends.

You can revoke these in **System Settings → Privacy & Security**.

## Contact

Replace this section with your support email before publishing:

`support@example.com`

## Changes

If this policy changes, the “Last updated” date above will be revised. Continued use of the app after changes constitutes acceptance of the updated policy where applicable by law.
