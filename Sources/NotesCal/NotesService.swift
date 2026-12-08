import Foundation
import AppKit
import SwiftUI

enum NotesError: LocalizedError {
    case compile
    case script(code: Int, message: String)

    var errorDescription: String? {
        switch self {
        case .compile:
            return "Could not compile the AppleScript used to talk to Notes."
        case .script(let code, let message):
            if code == -1743 {
                return "Access to Notes was denied. Allow NotesCal under Privacy & Security → Automation."
            }
            return "Notes error (\(code)): \(message)"
        }
    }
}

/// Apple has no public framework for Notes, so this talks to Notes.app through its
/// AppleScript dictionary (needs the Automation permission, prompted on first use).
final class NotesService {
    // NSAppleScript is not thread-safe, so all scripts run on one serial queue.
    private let queue = DispatchQueue(label: "notescal.applescript")

    // MARK: - Public API

    /// Fast bulk fetch of note metadata (no bodies). Bodies are loaded lazily.
    /// Smart folders list notes that also live in a real folder, so each note is
    /// kept once (from its real folder) and smart folders come back as membership.
    ///
    /// Each property is read for all notes in one Apple event; reading them
    /// folder by folder took several seconds with a few hundred notes.
    func fetchNotes() async throws -> NotesSnapshot {
        let d = try await run("""
        tell application "Notes"
            return {id of every folder, name of every folder, id of every note of every folder, ¬
                id of every note, name of every note, modification date of every note}
        end tell
        """)
        guard d.numberOfItems >= 6 else { return .empty }
        let folderIDs = strings(d.atIndex(1))
        let folderNames = strings(d.atIndex(2))
        let members = d.atIndex(3)
        let noteIDs = strings(d.atIndex(4))
        // `every note` lists a note once more for each smart folder it's in.
        let titles = Dictionary(zip(noteIDs, strings(d.atIndex(5)))) { first, _ in first }
        let modified = Dictionary(zip(noteIDs, dates(d.atIndex(6)))) { first, _ in first }

        let folders = folderIDs.indices.compactMap { i -> NotesListing.Folder? in
            guard i < folderNames.count, folderNames[i] != "Recently Deleted" else { return nil }
            return NotesListing.Folder(id: folderIDs[i], name: folderNames[i], noteIDs: strings(members?.atIndex(i + 1)))
        }
        let listing = NotesListing(folders: folders, titles: titles, modified: modified)
        let containers = try await realFolders(of: TimelineLogic.foldersToCheck(folders))
        let split = TimelineLogic.splitSmartFolders(TimelineLogic.noteRows(listing, containers: containers))
        return NotesSnapshot(rows: split.notes, smartFolders: split.smartFolders)
    }

    /// Folder id → the real folder its notes live in, for the given folders
    /// that are smart. A note's container is its real folder; only "container
    /// of note id …" resolves (the bulk and folder-element forms fail), so one
    /// note per folder is checked.
    private func realFolders(of folders: [NotesListing.Folder]) async throws -> [String: String] {
        let probes = folders.compactMap { f in f.noteIDs.first.map { (folder: f.id, note: $0) } }
        guard !probes.isEmpty else { return [:] }
        let list = probes.map { "\"\(esc($0.note))\"" }.joined(separator: ", ")
        let d = try await run("""
        tell application "Notes"
            set out to {}
            repeat with nId in {\(list)}
                try
                    -- Two steps: "id of (container of …)" in one go also fails.
                    set realFolder to container of note id (contents of nId)
                    set end of out to id of realFolder
                on error
                    set end of out to ""
                end try
            end repeat
            return out
        end tell
        """)
        let ids = strings(d)
        var containers: [String: String] = [:]
        for (probe, id) in zip(probes, ids) where !id.isEmpty && id != probe.folder {
            containers[probe.folder] = id
        }
        return containers
    }

    func plaintext(ofNoteID id: String) async throws -> String {
        let d = try await run("tell application \"Notes\" to return plaintext of note id \"\(esc(id))\"")
        return d.stringValue ?? ""
    }

    /// Creates a note in the default account/folder and returns its id.
    func createNote(title: String, lines: [String]) async throws -> String {
        let html = "<h1>\(htmlEscape(title))</h1>"
            + lines.map { $0.isEmpty ? "<div><br></div>" : "<div>\(htmlEscape($0))</div>" }.joined()
            + "<div><br></div>"
        let d = try await run("""
        tell application "Notes"
            set n to make new note with properties {body:"\(esc(html))"}
            return id of n
        end tell
        """)
        return d.stringValue ?? ""
    }

    /// Makes an empty note in the default folder and shows it in Notes, as
    /// Notes' own New Note does. Returns its id.
    func createAndShowEmptyNote() async throws -> String {
        let d = try await run("""
        tell application "Notes"
            set n to make new note with properties {body:"<div><br></div>"}
            activate
            show n
            return id of n
        end tell
        """)
        return d.stringValue ?? ""
    }

    func deleteNote(id: String) async throws {
        _ = try await run("""
        tell application "Notes"
            delete note id "\(esc(id))"
        end tell
        """)
    }

    /// HTML body of the note (may include images / attachment references).
    func htmlBody(ofNoteID id: String) async throws -> String {
        let d = try await run("tell application \"Notes\" to return body of note id \"\(esc(id))\"")
        return d.stringValue ?? ""
    }

    /// Builds ordered text/image blocks for a note. Images are de-duplicated by
    /// content hash so the same photo is not shown twice (attachment + inline HTML).
    func noteBlocks(ofNoteID id: String) async throws -> [NoteBlock] {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesCal", isDirectory: true)
            .appendingPathComponent(id.replacingOccurrences(of: "/", with: "_"), isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        // Attachment files → content hash map (first path wins).
        var hashToURL: [String: URL] = [:]
        let attPaths = try await exportAttachmentPaths(noteID: id, into: folder)
        for path in attPaths {
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  NSImage(data: data) != nil else { continue }
            let hash = Self.sha256(data)
            if hashToURL[hash] == nil {
                hashToURL[hash] = URL(fileURLWithPath: path)
            }
        }

        let html = (try? await htmlBody(ofNoteID: id)) ?? ""
        var blocks: [NoteBlock] = []
        // Keeps the HTML (for its layout) when it has any text at all.
        func appendText(ofHTML part: String) {
            if !Self.htmlToPlain(part).isEmpty { blocks.append(.html(part)) }
        }
        var usedHashes = Set<String>()
        var inlineIndex = 0

        // Walk HTML in order: text segments and whole <img> tags with
        // data:image payloads (whole tags, so the HTML around them stays valid).
        let pattern = #"<img\b[^>]*?data:image/(png|jpeg|jpg|gif|webp);base64,([A-Za-z0-9+/=\s]+)[^>]*>"#
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        var cursor = 0
        let matches = regex?.matches(in: html, range: full) ?? []

        for match in matches {
            // Text before this image.
            if match.range.location > cursor {
                appendText(ofHTML: ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor)))
            }
            guard match.numberOfRanges >= 3 else {
                cursor = match.range.location + match.range.length
                continue
            }
            let ext = ns.substring(with: match.range(at: 1)).lowercased()
            let b64 = ns.substring(with: match.range(at: 2))
            cursor = match.range.location + match.range.length

            guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters),
                  NSImage(data: data) != nil else { continue }
            let hash = Self.sha256(data)
            if usedHashes.contains(hash) { continue }
            usedHashes.insert(hash)

            if let existing = hashToURL[hash] {
                blocks.append(.image(existing))
            } else {
                let fileExt = ext == "jpg" ? "jpeg" : ext
                let file = folder.appendingPathComponent("inline-\(inlineIndex).\(fileExt)")
                inlineIndex += 1
                try? data.write(to: file)
                hashToURL[hash] = file
                blocks.append(.image(file))
            }
        }

        // Trailing text after last image.
        if cursor < ns.length {
            appendText(ofHTML: ns.substring(from: cursor))
        } else if matches.isEmpty {
            // No inline images — single text block from plaintext conversion of full HTML.
            appendText(ofHTML: html)
        }

        // Attachments that never appeared inline (e.g. non-embedded files).
        for (hash, url) in hashToURL where !usedHashes.contains(hash) {
            usedHashes.insert(hash)
            blocks.append(.image(url))
        }

        // Merge adjacent text and HTML blocks.
        return Self.mergeAdjacentText(blocks)
    }

    private func exportAttachmentPaths(noteID id: String, into folder: URL) async throws -> [String] {
        let d = try await run("""
        tell application "Notes"
            set theNote to note id "\(esc(id))"
            set attList to attachments of theNote
            set paths to {}
            set i to 0
            repeat with a in attList
                set i to i + 1
                set attName to name of a
                if attName is missing value or attName is "" then
                    set attName to "attachment-" & i
                end if
                set dest to "\(esc(folder.path))/" & attName
                try
                    save a in (POSIX file dest)
                    set end of paths to dest
                end try
            end repeat
            return paths
        end tell
        """)
        return strings(d)
    }

    private static func sha256(_ data: Data) -> String {
        // Lightweight content fingerprint (not crypto-critical).
        var hash: UInt64 = 14695981039346656037
        for b in data {
            hash ^= UInt64(b)
            hash &*= 1099511628211
        }
        // Include length so different-sized files diverge more easily.
        return "\(data.count)-\(hash)"
    }

    /// Public entry for cleaning leftover markup from Notes plaintext.
    static func stripResidualMarkup(_ text: String) -> String {
        htmlToPlain(text)
    }

    private static func htmlToPlain(_ html: String) -> String {
        var s = html

        // 1) Remove whole tags, including self-closing and multiline attributes.
        let blockPatterns = [
            #"<img\b[\s\S]*?>"#,
            #"<image\b[\s\S]*?>"#,
            #"<object\b[\s\S]*?>[\s\S]*?</object>"#,
            #"<video\b[\s\S]*?>[\s\S]*?</video>"#,
            #"<source\b[\s\S]*?>"#,
            #"<figure\b[\s\S]*?>[\s\S]*?</figure>"#,
            #"<a\b[\s\S]*?>"#,
            #"</a>"#,
            #"<span\b[\s\S]*?>"#,
            #"</span>"#,
            #"<font\b[\s\S]*?>"#,
            #"</font>"#,
        ]
        for pattern in blockPatterns {
            if let re = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
            }
        }

        // 2) Structural tags → newlines.
        for token in [
            "<br>", "<br/>", "<br />", "<br/ >",
            "</div>", "</p>", "</li>", "</h1>", "</h2>", "</h3>", "</h4>",
            "</tr>", "</td>", "</th>", "</ul>", "</ol>",
        ] {
            s = s.replacingOccurrences(of: token, with: "\n", options: .caseInsensitive)
        }

        // 3) Any remaining complete tags <...>.
        if let re = try? NSRegularExpression(pattern: #"<[^>]*>"#, options: []) {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }

        // 4) Orphaned opening fragments without a closing '>'.
        if let re = try? NSRegularExpression(pattern: #"<[^>\n]{0,400}"#, options: []) {
            s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
        }

        // 5) Common leftovers after broken img/src tags:  "/>  />  " />  style="..."
        let fragmentPatterns = [
            #"["']\s*/\s*>"#,                 // "/>  or '/>
            #"/\s*>"#,                         // />
            #"(?i)\bstyle\s*=\s*["'][^"']*["']"#,
            #"(?i)\bsrc\s*=\s*["'][^"']*["']"#,
            #"(?i)\b(?:width|height|class|id|alt|title|href)\s*=\s*["'][^"']*["']"#,
            #"(?i)\b(?:max-width|max-height)\s*:\s*[^;"'\s]+;?"#,
            #"["']\s*$"#,                      // trailing quote on a line
            #"^\s*["']"#,                      // leading quote on a line
        ]
        for pattern in fragmentPatterns {
            if let re = try? NSRegularExpression(pattern: pattern, options: [.anchorsMatchLines]) {
                s = re.stringByReplacingMatches(in: s, range: NSRange(s.startIndex..., in: s), withTemplate: "")
            }
        }

        // 6) HTML entities.
        let entities: [(String, String)] = [
            ("&nbsp;", " "), ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"),
            ("&quot;", "\""), ("&#39;", "'"), ("&apos;", "'"),
            ("&mdash;", "—"), ("&ndash;", "–"), ("&hellip;", "…"),
            ("&#118;", "v"), ("&#x27;", "'"),
        ]
        for (e, r) in entities {
            s = s.replacingOccurrences(of: e, with: r, options: .caseInsensitive)
        }

        // 7) Drop lines that are only punctuation / markup residue.
        let residueLine = try? NSRegularExpression(
            pattern: #"^[\s"'\/>=:_.;,\-]+$"#,
            options: [.anchorsMatchLines]
        )
        if let residueLine {
            s = residueLine.stringByReplacingMatches(
                in: s, range: NSRange(s.startIndex..., in: s), withTemplate: ""
            )
        }

        while s.contains("\n\n\n") {
            s = s.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func mergeAdjacentText(_ blocks: [NoteBlock]) -> [NoteBlock] {
        var out: [NoteBlock] = []
        for block in blocks {
            switch block {
            case .text(let raw):
                let t = htmlToPlain(raw)
                guard !t.isEmpty else { continue }
                if case .text(let prev)? = out.last {
                    out[out.count - 1] = .text(prev + "\n\n" + t)
                } else {
                    out.append(.text(t))
                }
            case .html(let part):
                if case .html(let prev)? = out.last {
                    out[out.count - 1] = .html(prev + part)
                } else {
                    out.append(block)
                }
            case .image:
                out.append(block)
            }
        }
        return out
    }

    func open(noteID: String) async {
        _ = try? await run("""
        tell application "Notes"
            activate
            show note id "\(esc(noteID))"
        end tell
        """)
    }

    // MARK: - Helpers

    private func run(_ source: String) async throws -> NSAppleEventDescriptor {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                var errorInfo: NSDictionary?
                guard let script = NSAppleScript(source: source) else {
                    continuation.resume(throwing: NotesError.compile)
                    return
                }
                let result = script.executeAndReturnError(&errorInfo)
                if let info = errorInfo {
                    let code = info[NSAppleScript.errorNumber] as? Int ?? 0
                    let message = info[NSAppleScript.errorMessage] as? String ?? "Unknown error"
                    continuation.resume(throwing: NotesError.script(code: code, message: message))
                } else {
                    continuation.resume(returning: result)
                }
            }
        }
    }

    private func strings(_ d: NSAppleEventDescriptor?) -> [String] {
        guard let d, d.numberOfItems > 0 else { return [] }
        return (1...d.numberOfItems).map { d.atIndex($0)?.stringValue ?? "" }
    }

    private func dates(_ d: NSAppleEventDescriptor?) -> [Date] {
        guard let d, d.numberOfItems > 0 else { return [] }
        return (1...d.numberOfItems).map { d.atIndex($0)?.dateValue ?? .distantPast }
    }

    private func esc(_ s: String) -> String {
        s.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: "\"", with: "\\\"")
    }

    private func htmlEscape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
    }
}
