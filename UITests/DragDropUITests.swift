// End-to-end UI tests for timeline drag and drop.
//
// Launches NotesCal in UI-test mode (NOTESCAL_UI_TEST=1: fixture notes, no
// Calendar/Notes/Reminders access, throwaway settings), finds rows and day
// headers through the Accessibility API, drags with real mouse events and
// checks where the row ended up. Run with UITests/run-ui-tests.sh.
//
// Needs Accessibility permission for the process running it (Terminal, or the
// CI runner). Exits 0 when every test passes, 1 on a failure, 2 when it can't run.

import AppKit
import ApplicationServices

// MARK: - Accessibility helpers

struct UIElement {
    let ax: AXUIElement

    func attribute<T>(_ name: String) -> T? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(ax, name as CFString, &value) == .success else { return nil }
        return value as? T
    }

    var identifier: String? { attribute(kAXIdentifierAttribute) }
    var children: [UIElement] {
        (attribute(kAXChildrenAttribute) as [AXUIElement]?)?.map(UIElement.init) ?? []
    }

    var frame: CGRect? {
        guard let posValue: AXValue = attribute(kAXPositionAttribute),
              let sizeValue: AXValue = attribute(kAXSizeAttribute) else { return nil }
        var pos = CGPoint.zero, size = CGSize.zero
        AXValueGetValue(posValue, .cgPoint, &pos)
        AXValueGetValue(sizeValue, .cgSize, &size)
        return CGRect(origin: pos, size: size)
    }

    /// Every title and value text under this element (to describe a dialog).
    func texts(depth: Int = 0) -> [String] {
        guard depth < 20 else { return [] }
        let own = [attribute(kAXTitleAttribute) as String?, attribute(kAXValueAttribute) as String?]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return own + children.flatMap { $0.texts(depth: depth + 1) }
    }

    /// Depth-first search; SwiftUI trees are shallow enough for this.
    func all(where match: (String) -> Bool, depth: Int = 0) -> [UIElement] {
        guard depth < 40 else { return [] }
        var found: [UIElement] = []
        if let id = identifier, match(id) { found.append(self) }
        for child in children { found += child.all(where: match, depth: depth + 1) }
        return found
    }
}

struct Failure: Error, CustomStringConvertible { let description: String }

final class App {
    let process = Process()
    let root: UIElement

    init(binary: String) throws {
        process.executableURL = URL(fileURLWithPath: binary)
        var env = ProcessInfo.processInfo.environment
        env["NOTESCAL_UI_TEST"] = "1"
        process.environment = env
        try process.run()
        root = UIElement(ax: AXUIElementCreateApplication(process.processIdentifier))
    }

    var isFrontmost: Bool {
        (root.attribute(kAXFrontmostAttribute) as Bool?) == true
            || NSWorkspace.shared.frontmostApplication?.processIdentifier == process.processIdentifier
    }

    /// On a fresh CI machine macOS can leave an "… would like to control this
    /// computer using accessibility features" prompt open. It stays frontmost
    /// and takes every click, so on CI (only) it's described and closed.
    func dismissAccessibilityPrompt() {
        guard ProcessInfo.processInfo.environment["CI"] == "true",
              let front = NSWorkspace.shared.frontmostApplication,
              front.processIdentifier != process.processIdentifier,
              front.bundleIdentifier?.localizedCaseInsensitiveContains("universalAccessAuthWarn") == true
                || front.localizedName == "Accessibility" else { return }
        let prompt = UIElement(ax: AXUIElementCreateApplication(front.processIdentifier))
        print("closing \(front.bundleIdentifier ?? "?") (\(front.localizedName ?? "?")): "
              + prompt.texts().joined(separator: " | "))
        front.terminate()
        Mouse.pause(0.5)
        if !front.isTerminated { front.forceTerminate() }
        Mouse.pause(0.5)
    }

    var window: UIElement? {
        let ax: AXUIElement? = root.attribute(kAXMainWindowAttribute)
            ?? (root.attribute(kAXWindowsAttribute) as [AXUIElement]?)?.first
        return ax.map(UIElement.init)
    }

    /// Makes the app frontmost and waits until it is. Without this the first
    /// mouse-down only activates the window (SwiftUI views don't accept first
    /// mouse), so no drag starts. Since macOS 14 activation is cooperative: a
    /// process with no UI of its own (this runner, a CI agent) can't hand it
    /// over with NSRunningApplication.activate() or AXFrontmost, and on CI
    /// neither works. A real click on the window's title bar always does, so
    /// that's the fallback. (The app also activates itself in UI-test mode.)
    func activate() throws {
        let deadline = Date().addingTimeInterval(10)
        repeat {
            if isFrontmost { return }
            dismissAccessibilityPrompt()
            NSRunningApplication(processIdentifier: process.processIdentifier)?.activate()
            AXUIElementSetAttributeValue(root.ax, kAXFrontmostAttribute as CFString, kCFBooleanTrue)
            if let window {
                AXUIElementPerformAction(window.ax, kAXRaiseAction as CFString)
                Mouse.pause(0.3)
                // Top edge of the title bar: window chrome, clear of toolbar items.
                if !isFrontmost, let f = window.frame {
                    Mouse.click(at: CGPoint(x: f.midX, y: f.minY + 5))
                }
            }
            Mouse.pause(0.3)
        } while Date() < deadline
        throw Failure(description: "NotesCal didn't become the frontmost app after 10s "
            + "(frontmost: \(NSWorkspace.shared.frontmostApplication?.localizedName ?? "none"), "
            + "window: \(window?.frame.map { "\($0)" } ?? "none"))")
    }

    /// The row titled `title`, on whichever day it is now.
    func row(titled title: String) throws -> UIElement {
        let suffix = "." + title
        if let e = root.all(where: { $0.hasPrefix("timeline.row.") && $0.hasSuffix(suffix) }).first,
           e.frame != nil { return e }
        throw Failure(description: "no row titled \"\(title)\"; rows on screen: \(rowIDs())")
    }

    func quit() {
        process.terminate()
        process.waitUntilExit()
    }

    /// The element whose identifier is exactly `id`, waiting up to `timeout`.
    func element(_ id: String, timeout: TimeInterval = 10) throws -> UIElement {
        let deadline = Date().addingTimeInterval(timeout)
        repeat {
            if let e = root.all(where: { $0 == id }).first, e.frame != nil { return e }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < deadline
        throw Failure(description: "no element \"\(id)\" after \(Int(timeout))s; rows on screen: \(rowIDs())")
    }

    func rowIDs() -> [String] { root.all(where: { $0.hasPrefix("timeline.row.") }).compactMap(\.identifier) }

    /// Waits until a row titled `title` is shown under day `dayKey`.
    func waitForRow(_ title: String, on dayKey: String, timeout: TimeInterval = 5) throws {
        _ = try element("timeline.row.\(dayKey).\(title)", timeout: timeout)
    }
}

// MARK: - Mouse

enum Mouse {
    static func post(_ type: CGEventType, at p: CGPoint) {
        CGEvent(mouseEventSource: nil, mouseType: type, mouseCursorPosition: p, mouseButton: .left)?
            .post(tap: .cghidEventTap)
    }

    static func click(at p: CGPoint) {
        post(.mouseMoved, at: p); pause(0.1)
        post(.leftMouseDown, at: p); pause(0.05)
        post(.leftMouseUp, at: p)
    }

    static func pause(_ seconds: TimeInterval) {
        RunLoop.current.run(until: Date().addingTimeInterval(seconds))
    }

    /// Press, move in small steps (AppKit needs several drag events before it
    /// starts a drag session), hover on the target, release.
    static func drag(from a: CGPoint, to b: CGPoint) {
        post(.mouseMoved, at: a); pause(0.2)
        post(.leftMouseDown, at: a); pause(0.3)
        let steps = 30
        for i in 1...steps {
            let t = CGFloat(i) / CGFloat(steps)
            post(.leftMouseDragged, at: CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t))
            pause(0.02)
        }
        // Wiggle on the target so drop delegates get enter/update callbacks.
        post(.leftMouseDragged, at: CGPoint(x: b.x + 2, y: b.y)); pause(0.15)
        post(.leftMouseDragged, at: b); pause(0.4)
        post(.leftMouseUp, at: b); pause(0.5)
    }
}

/// A grab point on a row's title, right of the checkbox and away from the
/// folder label at the trailing edge.
func grabPoint(_ f: CGRect) -> CGPoint { CGPoint(x: f.minX + min(120, f.width / 3), y: f.midY) }

// MARK: - Tests

let cal = Calendar.current
let today = cal.startOfDay(for: Date())
func dayKey(_ offset: Int) -> String {
    let d = cal.date(byAdding: .day, value: offset, to: today)!
    let c = cal.dateComponents([.year, .month, .day], from: d)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}

struct UITest {
    let name: String
    let run: (App) throws -> Void
}

let tests: [UITest] = [
    UITest(name: "fixture rows are on screen") { app in
        try app.waitForRow("UI Test Note A", on: dayKey(0), timeout: 15)
        try app.waitForRow("UI Test Note B", on: dayKey(2))
    },
    UITest(name: "drop a note on another day's header moves it there") { app in
        let row = try app.element("timeline.row.\(dayKey(0)).UI Test Note A")
        let header = try app.element("timeline.day.\(dayKey(2))")
        Mouse.drag(from: grabPoint(row.frame!), to: CGPoint(x: header.frame!.midX, y: header.frame!.midY))
        try app.waitForRow("UI Test Note A", on: dayKey(2))
    },
    UITest(name: "drop a note on a row of another day moves it to that day") { app in
        // Wherever A is now, so a failure above doesn't fail this test too.
        let row = try app.row(titled: "UI Test Note A")
        let target = try app.element("timeline.row.\(dayKey(3)).UI Test Note C")
        Mouse.drag(from: grabPoint(row.frame!), to: grabPoint(target.frame!))
        try app.waitForRow("UI Test Note A", on: dayKey(3))
    },
    UITest(name: "drop back on today restores the note") { app in
        let row = try app.element("timeline.row.\(dayKey(3)).UI Test Note A")
        let header = try app.element("timeline.day.\(dayKey(0))")
        Mouse.drag(from: grabPoint(row.frame!), to: CGPoint(x: header.frame!.midX, y: header.frame!.midY))
        try app.waitForRow("UI Test Note A", on: dayKey(0))
    },
]

// MARK: - Runner

let args = CommandLine.arguments
guard args.count == 2 else {
    print("usage: DragDropUITests <path to NotesCal binary>")
    exit(2)
}
guard AXIsProcessTrustedWithOptions([kAXTrustedCheckOptionPrompt.takeUnretainedValue(): true] as CFDictionary) else {
    print("""
    UI tests need Accessibility permission for the app running them (Terminal, iTerm, \
    or the CI runner): System Settings → Privacy & Security → Accessibility.
    """)
    exit(2)
}

/// Whether posted mouse events reach the screen: a locked or headless session
/// drops them, and then no click or drag can work.
func describeSession() {
    let session = CGSessionCopyCurrentDictionary() as? [String: Any] ?? [:]
    let target = CGPoint(x: 300, y: 300)
    Mouse.post(.mouseMoved, at: target)
    Mouse.pause(0.3)
    let now = CGEvent(source: nil)?.location ?? .zero
    print("session: onConsole=\(session[kCGSessionOnConsoleKey as String] ?? "?") "
          + "locked=\(session["CGSSessionScreenIsLocked"] ?? "no") "
          + "postEventAccess=\(CGPreflightPostEventAccess()) "
          + "cursor moved to \(target)? \(now == target) (at \(now))")
}
describeSession()

let app: App
do { app = try App(binary: args[1]) } catch {
    print("could not launch \(args[1]): \(error)")
    exit(2)
}
Mouse.pause(2)

var failed = 0
for test in tests {
    do {
        try app.activate()
        try test.run(app)
        print("✔ \(test.name)")
    } catch {
        failed += 1
        print("✘ \(test.name): \(error)")
    }
}
app.quit()
if failed > 0 {
    // The app logs drag starts, drops and moves: shows how far a failed drag got.
    print("NotesCal drag log:")
    let log = Process()
    log.executableURL = URL(fileURLWithPath: "/usr/bin/log")
    log.arguments = ["show", "--last", "5m", "--style", "compact",
                     "--predicate", "subsystem == \"com.example.NotesCal\""]
    try? log.run()
    log.waitUntilExit()
}
print(failed == 0 ? "All \(tests.count) UI tests passed." : "\(failed) of \(tests.count) UI tests failed.")
exit(failed == 0 ? 0 : 1)
