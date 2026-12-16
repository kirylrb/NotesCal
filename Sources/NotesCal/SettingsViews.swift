import SwiftUI
import AppKit

// MARK: - Settings

struct SettingsView: View {
    @EnvironmentObject var focusTimer: FocusTimer
    @EnvironmentObject var store: Store

    var body: some View {
        Form {
            Section {
                Picker("Check Notes for changes", selection: $store.updateInterval) {
                    ForEach(Store.UpdateInterval.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Updates")
            } footer: {
                Text("Calendar and Reminders update as soon as they change. Checks pause while NotesCal is hidden or covered and catch up when you come back. Refresh (⌘R) checks now.")
            }

            Section {
                Picker("Duration", selection: $focusTimer.durationMinutes) {
                    ForEach(FocusTimer.durationOptions, id: \.self) { minutes in
                        Text(minutes == 1 ? "1 minute" : "\(minutes) minutes")
                            .tag(minutes)
                    }
                }
                .pickerStyle(.menu)

                Picker("Notification sound", selection: $focusTimer.notificationSoundID) {
                    Text("Default").tag(FocusTimer.defaultSoundID)
                    if !FocusTimer.clockSoundOptions.isEmpty {
                        Section("Clock") {
                            ForEach(FocusTimer.clockSoundOptions) { opt in
                                Text(opt.title).tag(opt.id)
                            }
                        }
                    }
                    if !FocusTimer.systemSoundOptions.isEmpty {
                        Section("System alerts") {
                            ForEach(FocusTimer.systemSoundOptions) { opt in
                                Text(opt.title).tag(opt.id)
                            }
                        }
                    }
                }
                .pickerStyle(.menu)

                Picker("Repeat sound", selection: $focusTimer.soundRepeatCount) {
                    ForEach(FocusTimer.repeatOptions, id: \.self) { n in
                        Text(n == 1 ? "Once" : "\(n) times")
                            .tag(n)
                    }
                }
                .pickerStyle(.menu)
            } header: {
                Text("Focus timer")
            } footer: {
                Text("Clock sounds come from the same ToneLibrary ringtones as the Clock app (Radar, Ripples, …). Changing the sound plays a preview.")
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 380, minHeight: 220)
        .padding()
    }
}
