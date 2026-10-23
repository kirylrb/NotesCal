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
    func fetchNotes() async throws -> [TimelineItem] {
        let d = try await run("""
        tell application "Notes"
            set allIds to {}
            set allNames to {}
            set allMods to {}
            set allFolders to {}
            repeat with f in folders
                set fName to name of f
                if fName is not "Recently Deleted" then
                    set nIds to id of every note of f
                    set c to count of nIds
                    if c > 0 then
                        set allIds to allIds & nIds
                        set allNames to allNames & (name of every note of f)
                        set allMods to allMods & (modification date of every note of f)
                        repeat c times
                            set end of allFolders to fName
                        end repeat
                    end if
                end if
            end repeat
            return {allIds, allNames, allMods, allFolders}
        end tell
        """)

        guard d.numberOfItems >= 4 else { return [] }
        let ids = strings(d.atIndex(1))
        let names = strings(d.atIndex(2))
        let mods = dates(d.atIndex(3))
        let folders = strings(d.atIndex(4))
        let count = min(ids.count, names.count, mods.count, folders.count)

        return (0..<count).map { i in
            TimelineItem(
                id: "note:\(ids[i])",
                kind: .note,
                sourceID: ids[i],
                title: names[i].isEmpty ? "Untitled note" : names[i],
                date: mods[i],
                container: folders[i],
                color: .yellow
            )
        }
    }

    func plaintext(ofNoteID id: String) async throws -> String {
        let d = try await run("tell application \"Notes\" to return plaintext of note id \"\(esc(id))\"")
        return d.stringValue ?? ""
    }

    /// Creates a note in the default account/folder and returns its id.
    func createNote(title: String, lines: [String]) async throws -> String {
        let html = "<h1>\(htmlEscape(title))</h1>"
            + lines.map { "<div>\(htmlEscape($0))</div>" }.joined()
            + "<div><br></div>"
        let d = try await run("""
        tell application "Notes"
            set n to make new note with properties {body:"\(esc(html))"}
            return id of n
        end tell
        """)
        return d.stringValue ?? ""
    }

    /// Updates title and body text while preserving existing image attachments.
    /// Images are collected from the current HTML body and attachment files, then
    /// re-embedded as data-URI `<img>` tags so Notes does not drop them on save.
    func updateNote(id: String, title: String, body: String) async throws {
        let images = try await collectImagePayloads(forNoteID: id)

        var html = "<h1>\(htmlEscape(title))</h1>"
        for line in body.components(separatedBy: "\n") {
            if line.isEmpty {
                html += "<div><br></div>"
            } else {
                html += "<div>\(htmlEscape(line))</div>"
            }
        }
        for payload in images {
            html += "<div><img src=\"data:\(payload.mime);base64,\(payload.base64)\"></div>"
        }

        _ = try await run("""
        tell application "Notes"
            set n to note id "\(esc(id))"
            set name of n to "\(esc(title))"
            set body of n to "\(esc(html))"
        end tell
        """)
    }

    private struct ImagePayload {
        let mime: String
        let base64: String
    }

    /// Unique image payloads currently on a note (inline HTML + file attachments).
    private func collectImagePayloads(forNoteID id: String) async throws -> [ImagePayload] {
        var seen = Set<String>()
        var payloads: [ImagePayload] = []

        func append(data: Data, mime: String) {
            guard NSImage(data: data) != nil else { return }
            let hash = Self.sha256(data)
            guard seen.insert(hash).inserted else { return }
            payloads.append(ImagePayload(mime: mime, base64: data.base64EncodedString()))
        }

        if let html = try? await htmlBody(ofNoteID: id) {
            let pattern = #"data:image/(png|jpeg|jpg|gif|webp);base64,([A-Za-z0-9+/=]+)"#
            if let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) {
                let ns = html as NSString
                for match in regex.matches(in: html, range: NSRange(location: 0, length: ns.length)) {
                    guard match.numberOfRanges >= 3 else { continue }
                    let ext = ns.substring(with: match.range(at: 1)).lowercased()
                    let b64 = ns.substring(with: match.range(at: 2))
                    guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { continue }
                    let mime = "image/" + (ext == "jpg" ? "jpeg" : ext)
                    append(data: data, mime: mime)
                }
            }
        }

        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("NotesCal-edit", isDirectory: true)
            .appendingPathComponent(id.replacingOccurrences(of: "/", with: "_"), isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        if let paths = try? await exportAttachmentPaths(noteID: id, into: folder) {
            for path in paths {
                let url = URL(fileURLWithPath: path)
                guard let data = try? Data(contentsOf: url) else { continue }
                let ext = url.pathExtension.lowercased()
                let mime: String
                switch ext {
                case "png": mime = "image/png"
                case "gif": mime = "image/gif"
                case "webp": mime = "image/webp"
                case "heic", "heif": mime = "image/heic"
                case "tif", "tiff": mime = "image/tiff"
                default: mime = "image/jpeg"
                }
                append(data: data, mime: mime)
            }
        }

        return payloads
    }

    /// Deletes a note by id.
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
        var usedHashes = Set<String>()
        var inlineIndex = 0

        // Walk HTML in order: text segments and data:image payloads.
        let pattern = #"data:image/(png|jpeg|jpg|gif|webp);base64,([A-Za-z0-9+/=]+)"#
        let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        let ns = html as NSString
        let full = NSRange(location: 0, length: ns.length)
        var cursor = 0
        let matches = regex?.matches(in: html, range: full) ?? []

        for match in matches {
            // Text before this image.
            if match.range.location > cursor {
                let pre = ns.substring(with: NSRange(location: cursor, length: match.range.location - cursor))
                let plain = Self.htmlToPlain(pre)
                if !plain.isEmpty { blocks.append(.text(plain)) }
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
            let tail = ns.substring(from: cursor)
            let plain = Self.htmlToPlain(tail)
            if !plain.isEmpty { blocks.append(.text(plain)) }
        } else if matches.isEmpty {
            // No inline images — single text block from plaintext conversion of full HTML.
            let plain = Self.htmlToPlain(html)
            if !plain.isEmpty { blocks.append(.text(plain)) }
        }

        // Attachments that never appeared inline (e.g. non-embedded files).
        for (hash, url) in hashToURL where !usedHashes.contains(hash) {
            usedHashes.insert(hash)
            blocks.append(.image(url))
        }

        // Merge adjacent text blocks.
        return Self.mergeAdjacentText(blocks)
    }

    /// Legacy helper: unique image URLs only (no text), de-duplicated.
    func imageAttachmentURLs(ofNoteID id: String) async throws -> [URL] {
        try await noteBlocks(ofNoteID: id).compactMap {
            if case .image(let u) = $0 { return u }
            return nil
        }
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
