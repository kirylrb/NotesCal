import Foundation
import AppKit
import UserNotifications
import Combine

/// Configurable focus timer. Posts system notification(s) when it ends.
@MainActor
final class FocusTimer: ObservableObject {
    private static let notificationID = "notescal.focus.timer"
    private static let soundKey = "NotesCal.focusNotificationSound"
    private static let durationKey = "NotesCal.focusDurationMinutes"
    private static let repeatKey = "NotesCal.focusSoundRepeatCount"

    /// Special value meaning the system default notification sound.
    static let defaultSoundID = "__default__"

    static let durationOptions = [5, 10, 15, 20, 25, 30, 45, 60, 90]
    static let repeatOptions = Array(1...10)

    @Published private(set) var remaining: TimeInterval?
    @Published private(set) var isRunning = false

    /// Focus length in minutes (persisted).
    @Published var durationMinutes: Int {
        didSet {
            let clamped = min(max(durationMinutes, 1), 180)
            if clamped != durationMinutes {
                durationMinutes = clamped
                return
            }
            UserDefaults.standard.set(durationMinutes, forKey: Self.durationKey)
        }
    }

    /// How many times to play the alert sound when the timer ends (persisted).
    @Published var soundRepeatCount: Int {
        didSet {
            let clamped = min(max(soundRepeatCount, 1), 10)
            if clamped != soundRepeatCount {
                soundRepeatCount = clamped
                return
            }
            UserDefaults.standard.set(soundRepeatCount, forKey: Self.repeatKey)
        }
    }

    /// Selected sound: `defaultSoundID` or a system sound base name.
    @Published var notificationSoundID: String {
        didSet {
            UserDefaults.standard.set(notificationSoundID, forKey: Self.soundKey)
            if suppressSoundPreview { return }
            previewSelectedSound()
        }
    }

    private var endDate: Date?
    private var ticker: Timer?
    private var authorized = false
    private var previewSound: NSSound?
    private var suppressSoundPreview = true
    private var repeatWorkItems: [DispatchWorkItem] = []

    static let systemSoundNames: [String] = {
        let preferred = [
            "Submarine", "Hero", "Glass", "Blow", "Funk", "Sosumi",
            "Purr", "Morse", "Frog", "Basso", "Ping"
        ]
        // Local constant: this initializer closure isn't main-actor isolated.
        let minSoundDuration: TimeInterval = 0.45
        var seen = Set<String>()
        var result: [String] = []

        func consider(_ name: String) {
            guard !seen.contains(name) else { return }
            guard let sound = NSSound(named: NSSound.Name(name)) else { return }
            if sound.duration >= minSoundDuration || preferred.contains(name) {
                if sound.duration >= 0.2 {
                    seen.insert(name)
                    result.append(name)
                }
            }
        }

        for name in preferred { consider(name) }

        let dir = URL(fileURLWithPath: "/System/Library/Sounds")
        let exts: Set<String> = ["aiff", "caf", "wav"]
        if let files = try? FileManager.default.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: nil
        ) {
            for url in files where exts.contains(url.pathExtension.lowercased()) {
                consider(url.deletingPathExtension().lastPathComponent)
            }
        }

        return result.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending }
    }()

    var duration: TimeInterval { TimeInterval(durationMinutes * 60) }

    var label: String {
        guard isRunning, let remaining else { return "Focus" }
        let total = max(0, Int(remaining.rounded(.up)))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    init() {
        let savedDuration = UserDefaults.standard.object(forKey: Self.durationKey) as? Int
        durationMinutes = savedDuration.map { min(max($0, 1), 180) } ?? 25

        let savedRepeat = UserDefaults.standard.object(forKey: Self.repeatKey) as? Int
        soundRepeatCount = savedRepeat.map { min(max($0, 1), 10) } ?? 1

        let saved = UserDefaults.standard.string(forKey: Self.soundKey)
        if let saved, saved == Self.defaultSoundID || Self.systemSoundNames.contains(saved) {
            notificationSoundID = saved
        } else if Self.systemSoundNames.contains("Submarine") {
            notificationSoundID = "Submarine"
        } else {
            notificationSoundID = Self.defaultSoundID
        }

        // Allow previews only after init finishes (avoids playing on launch).
        Task { @MainActor in
            self.suppressSoundPreview = false
        }
    }

    func toggle() {
        if isRunning {
            cancel()
        } else {
            Task { await start() }
        }
    }

    func start() async {
        await requestAuthorizationIfNeeded()
        cancel()

        let end = Date().addingTimeInterval(duration)
        endDate = end
        remaining = duration
        isRunning = true
        if authorized {
            scheduleNotifications(at: end)
        }
        startTicker()
    }

    func cancel() {
        ticker?.invalidate()
        ticker = nil
        endDate = nil
        remaining = nil
        isRunning = false
        cancelRepeatPlayback()
        let ids = (0..<10).map { "\(Self.notificationID).\($0)" }
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ids + [Self.notificationID])
    }

    /// Play the selected sound once (or `times` times with spacing).
    func previewSelectedSound(times: Int = 1) {
        playSound(times: max(1, times))
    }

    private func playSound(times: Int) {
        cancelRepeatPlayback()
        let count = max(1, times)
        let spacing = soundSpacing()

        for i in 0..<count {
            let item = DispatchWorkItem { [weak self] in
                self?.playOneShot()
            }
            repeatWorkItems.append(item)
            DispatchQueue.main.asyncAfter(deadline: .now() + spacing * Double(i), execute: item)
        }
    }

    private func playOneShot() {
        previewSound?.stop()
        let name: String
        if notificationSoundID == Self.defaultSoundID {
            name = "Submarine"
        } else {
            name = notificationSoundID
        }
        if let s = NSSound(named: NSSound.Name(name))
            ?? NSSound(named: NSSound.Name("Glass")) {
            previewSound = s
            s.play()
        } else {
            NSSound.beep()
        }
    }

    private func soundSpacing() -> TimeInterval {
        let name = notificationSoundID == Self.defaultSoundID ? "Submarine" : notificationSoundID
        if let s = NSSound(named: NSSound.Name(name)), s.duration > 0.3 {
            return s.duration + 0.15
        }
        return 1.2
    }

    private func cancelRepeatPlayback() {
        repeatWorkItems.forEach { $0.cancel() }
        repeatWorkItems.removeAll()
        previewSound?.stop()
    }

    private func startTicker() {
        ticker?.invalidate()
        let t = Timer(timeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.tick()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        ticker = t
    }

    private func tick() {
        guard let endDate else {
            cancel()
            return
        }
        let left = endDate.timeIntervalSinceNow
        if left <= 0 {
            remaining = nil
            isRunning = false
            ticker?.invalidate()
            ticker = nil
            self.endDate = nil
            // Local repeats (covers foreground; notifications cover background).
            playSound(times: soundRepeatCount)
            return
        }
        remaining = left
    }

    private func requestAuthorizationIfNeeded() async {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            authorized = true
        case .notDetermined:
            do {
                authorized = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            } catch {
                authorized = false
            }
        default:
            authorized = false
        }
    }

    private func scheduleNotifications(at date: Date) {
        let center = UNUserNotificationCenter.current()
        let baseIds = (0..<10).map { "\(Self.notificationID).\($0)" }
        center.removePendingNotificationRequests(withIdentifiers: baseIds + [Self.notificationID])

        let spacing = soundSpacing()
        let count = soundRepeatCount
        let baseInterval = max(date.timeIntervalSinceNow, 1)

        for i in 0..<count {
            let content = UNMutableNotificationContent()
            if i == 0 {
                content.title = "Focus session finished"
                content.body = "Your \(durationMinutes)-minute timer is done."
            } else {
                content.title = "Focus session finished"
                content.body = "Alert \(i + 1) of \(count)"
            }
            content.sound = unSound(for: notificationSoundID)

            let interval = baseInterval + spacing * Double(i)
            let trigger = UNTimeIntervalNotificationTrigger(timeInterval: interval, repeats: false)
            let request = UNNotificationRequest(
                identifier: "\(Self.notificationID).\(i)",
                content: content,
                trigger: trigger
            )
            center.add(request)
        }
    }

    private func unSound(for id: String) -> UNNotificationSound {
        if id == Self.defaultSoundID {
            return .default
        }
        return UNNotificationSound(named: UNNotificationSoundName(id))
    }
}
