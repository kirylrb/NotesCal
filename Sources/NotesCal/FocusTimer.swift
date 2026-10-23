import Foundation
import AppKit
import UserNotifications
import Combine

/// One selectable timer alert sound (Clock ringtone, system alert, or default).
struct TimerSoundOption: Identifiable, Hashable {
    /// Stable id stored in UserDefaults (`__default__`, `sys:Glass`, `file:/path/...`).
    let id: String
    let title: String
    /// Optional file on disk (Clock / ToneLibrary). Nil for named system alerts.
    let fileURL: URL?
    /// NSSound / UNNotificationSound base name when not using a file.
    let systemName: String?

    /// Shared with FocusTimer; kept here so static init is not main-actor isolated.
    static let defaultID = "__default__"

    static let `default` = TimerSoundOption(
        id: defaultID,
        title: "Default",
        fileURL: nil,
        systemName: nil
    )
}

/// Configurable focus timer. Posts system notification(s) when it ends.
@MainActor
final class FocusTimer: ObservableObject {
    private static let notificationID = "notescal.focus.timer"
    private static let soundKey = "NotesCal.focusNotificationSound"
    private static let durationKey = "NotesCal.focusDurationMinutes"
    private static let repeatKey = "NotesCal.focusSoundRepeatCount"

    static let defaultSoundID = TimerSoundOption.defaultID
    static let durationOptions = [5, 10, 15, 20, 25, 30, 45, 60, 90]
    static let repeatOptions = Array(1...10)

    @Published private(set) var remaining: TimeInterval?
    @Published private(set) var isRunning = false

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

    /// Clock-style ringtones from ToneLibrary (same library the Clock app uses).
    static let clockSoundOptions: [TimerSoundOption] = {
        discoverToneLibrarySounds()
    }()

    /// Classic macOS alert sounds (`/System/Library/Sounds`).
    static let systemSoundOptions: [TimerSoundOption] = {
        discoverClassicSystemSounds()
    }()

    /// Flat list for lookup by id.
    static let allSoundOptions: [TimerSoundOption] = {
        [TimerSoundOption.default] + clockSoundOptions + systemSoundOptions
    }()

    /// Legacy name list kept for any older call sites.
    static var systemSoundNames: [String] {
        systemSoundOptions.map(\.title)
    }

    var duration: TimeInterval { TimeInterval(durationMinutes * 60) }

    var label: String {
        guard isRunning, let remaining else { return "Focus" }
        let total = max(0, Int(remaining.rounded(.up)))
        let m = total / 60
        let s = total % 60
        return String(format: "%d:%02d", m, s)
    }

    var selectedSoundOption: TimerSoundOption {
        Self.allSoundOptions.first { $0.id == notificationSoundID } ?? .default
    }

    init() {
        let savedDuration = UserDefaults.standard.object(forKey: Self.durationKey) as? Int
        durationMinutes = savedDuration.map { min(max($0, 1), 180) } ?? 25

        let savedRepeat = UserDefaults.standard.object(forKey: Self.repeatKey) as? Int
        soundRepeatCount = savedRepeat.map { min(max($0, 1), 10) } ?? 1

        let saved = UserDefaults.standard.string(forKey: Self.soundKey)
        if let saved, Self.allSoundOptions.contains(where: { $0.id == saved }) {
            notificationSoundID = saved
        } else if let radar = Self.clockSoundOptions.first(where: {
            $0.title.localizedCaseInsensitiveContains("Radar")
        }) {
            notificationSoundID = radar.id
        } else if let firstClock = Self.clockSoundOptions.first {
            notificationSoundID = firstClock.id
        } else {
            notificationSoundID = Self.defaultSoundID
        }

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

    func previewSelectedSound(times: Int = 1) {
        playSound(times: max(1, times))
    }

    // MARK: - Sound discovery

    private static func discoverToneLibrarySounds() -> [TimerSoundOption] {
        let roots = [
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/Ringtones",
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Versions/A/Resources/AlertTones",
            // Fallbacks seen on some OS builds
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Resources/Ringtones",
            "/System/Library/PrivateFrameworks/ToneLibrary.framework/Resources/AlertTones",
        ]
        let exts: Set<String> = ["m4r", "caf", "aiff", "aif", "wav", "mp3"]
        var byTitle: [String: TimerSoundOption] = [:]

        for root in roots {
            let dir = URL(fileURLWithPath: root)
            guard let files = try? FileManager.default.contentsOfDirectory(
                at: dir,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            ) else { continue }

            for url in files {
                let ext = url.pathExtension.lowercased()
                guard exts.contains(ext) else { continue }
                // Prefer full-length ringtones; skip tiny previews if any
                if let values = try? url.resourceValues(forKeys: [.fileSizeKey]),
                   let size = values.fileSize, size < 8_000 {
                    continue
                }
                var title = url.deletingPathExtension().lastPathComponent
                title = title.replacingOccurrences(of: "_", with: " ")
                // Keep first path per display title
                if byTitle[title] == nil {
                    byTitle[title] = TimerSoundOption(
                        id: "file:" + url.path,
                        title: title,
                        fileURL: url,
                        systemName: nil
                    )
                }
            }
        }

        return byTitle.values.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    private static func discoverClassicSystemSounds() -> [TimerSoundOption] {
        let preferred = [
            "Submarine", "Hero", "Glass", "Blow", "Funk", "Sosumi",
            "Purr", "Morse", "Frog", "Basso", "Ping"
        ]
        let minDuration: TimeInterval = 0.45
        var seen = Set<String>()
        var result: [TimerSoundOption] = []

        func consider(name: String, force: Bool) {
            guard !seen.contains(name) else { return }
            guard let sound = NSSound(named: NSSound.Name(name)) else { return }
            if force || sound.duration >= minDuration {
                if sound.duration >= 0.2 {
                    seen.insert(name)
                    result.append(TimerSoundOption(
                        id: "sys:" + name,
                        title: name,
                        fileURL: nil,
                        systemName: name
                    ))
                }
            }
        }

        for name in preferred { consider(name: name, force: true) }

        let dir = URL(fileURLWithPath: "/System/Library/Sounds")
        let exts: Set<String> = ["aiff", "caf", "wav"]
        if let files = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) {
            for url in files where exts.contains(url.pathExtension.lowercased()) {
                consider(name: url.deletingPathExtension().lastPathComponent, force: false)
            }
        }
        return result.sorted {
            $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending
        }
    }

    // MARK: - Playback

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
        let option = selectedSoundOption
        if let url = option.fileURL, let s = NSSound(contentsOf: url, byReference: true) {
            previewSound = s
            s.play()
            return
        }
        if let name = option.systemName, let s = NSSound(named: NSSound.Name(name)) {
            previewSound = s
            s.play()
            return
        }
        // Default: prefer a Clock ringtone if present, else classic Submarine
        if let radar = Self.clockSoundOptions.first(where: {
            $0.title.localizedCaseInsensitiveContains("Radar")
        }), let url = radar.fileURL, let s = NSSound(contentsOf: url, byReference: true) {
            previewSound = s
            s.play()
        } else if let s = NSSound(named: NSSound.Name("Submarine")) ?? NSSound(named: NSSound.Name("Glass")) {
            previewSound = s
            s.play()
        } else {
            NSSound.beep()
        }
    }

    private func soundSpacing() -> TimeInterval {
        let option = selectedSoundOption
        if let url = option.fileURL, let s = NSSound(contentsOf: url, byReference: true), s.duration > 0.3 {
            return min(s.duration + 0.15, 8)
        }
        if let name = option.systemName, let s = NSSound(named: NSSound.Name(name)), s.duration > 0.3 {
            return s.duration + 0.15
        }
        return 1.5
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

        let unSound = prepareNotificationSound()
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
            content.sound = unSound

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

    /// Copies a Clock ringtone into the app container `Library/Sounds` so
    /// `UNNotificationSound(named:)` can find it (required by UserNotifications).
    private func prepareNotificationSound() -> UNNotificationSound {
        let option = selectedSoundOption
        if option.id == Self.defaultSoundID {
            return .default
        }
        if let name = option.systemName {
            return UNNotificationSound(named: UNNotificationSoundName(name))
        }
        if let source = option.fileURL {
            if let copiedName = copySoundIntoAppLibrary(from: source) {
                return UNNotificationSound(named: UNNotificationSoundName(copiedName))
            }
        }
        return .default
    }

    private func copySoundIntoAppLibrary(from source: URL) -> String? {
        guard let library = FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first else {
            return nil
        }
        let soundsDir = library.appendingPathComponent("Sounds", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: soundsDir, withIntermediateDirectories: true)
            let destName = "NotesCal-" + source.lastPathComponent
            let dest = soundsDir.appendingPathComponent(destName)
            if FileManager.default.fileExists(atPath: dest.path) {
                try? FileManager.default.removeItem(at: dest)
            }
            try FileManager.default.copyItem(at: source, to: dest)
            return destName
        } catch {
            return nil
        }
    }
}
