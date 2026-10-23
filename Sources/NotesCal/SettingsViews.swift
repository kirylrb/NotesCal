import SwiftUI
import AppKit

// MARK: - Settings (Focus timer)

struct FocusTimerSettingsView: View {
    @EnvironmentObject var focusTimer: FocusTimer

    var body: some View {
        Form {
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
                    ForEach(FocusTimer.systemSoundNames, id: \.self) { name in
                        Text(name).tag(name)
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
                Text("Changing the sound plays a preview. When the timer ends, the sound repeats the chosen number of times (local playback and staggered notifications).")
            }
        }
        .formStyle(.grouped)
        .frame(minWidth: 380, minHeight: 220)
        .padding()
    }
}

