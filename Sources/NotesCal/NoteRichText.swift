import SwiftUI
import AppKit

// MARK: - Note text with its layout

/// A run of a note's HTML shown with the note's own layout (headings, bold and
/// italic, lists, tables, monospaced text, links), selectable, at the user's
/// text size. An NSTextView, because SwiftUI's Text can't lay out lists or
/// tables.
struct NoteRichText: NSViewRepresentable {
    @EnvironmentObject var textAppearance: TextAppearance
    let html: String

    func makeNSView(context: Context) -> NSTextView {
        // TextKit 1: TextKit 2 doesn't lay out tables (NSTextTable).
        let view = NSTextView(usingTextLayoutManager: false)
        view.isEditable = false
        view.isSelectable = true
        view.drawsBackground = false
        view.textContainerInset = .zero
        view.textContainer?.lineFragmentPadding = 0
        view.textContainer?.widthTracksTextView = true
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.linkTextAttributes = [
            .foregroundColor: NSColor.linkColor,
            .underlineStyle: NSUnderlineStyle.single.rawValue,
            .cursor: NSCursor.pointingHand,
        ]
        return view
    }

    func updateNSView(_ view: NSTextView, context: Context) {
        let key = "\(textAppearance.bodyFontSize)|\(html.hashValue)"
        guard context.coordinator.renderedKey != key else { return }
        context.coordinator.renderedKey = key
        let text = NoteHTMLRenderer.attributedString(html: html, bodySize: textAppearance.bodyFontSize)
        view.textStorage?.setAttributedString(text)
        context.coordinator.measure.setAttributedString(text)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView view: NSTextView, context: Context) -> CGSize? {
        // Without a width (an ideal-size query), answer narrower than the
        // detail column's minimum, so the note can't make the column wider.
        let width = proposal.width.flatMap { $0.isFinite && $0 > 0 ? $0 : nil } ?? 300
        return CGSize(width: width, height: context.coordinator.height(forWidth: width))
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    final class Coordinator {
        /// The size and HTML last rendered, so updates don't import it again.
        var renderedKey: String?

        /// A copy of the text laid out off screen to measure its height at a
        /// given width, so measuring never changes the width the view draws at.
        let measure = NSTextStorage()
        private let layout = NSLayoutManager()
        private let container = NSTextContainer()

        init() {
            container.lineFragmentPadding = 0
            layout.addTextContainer(container)
            measure.addLayoutManager(layout)
        }

        func height(forWidth width: CGFloat) -> CGFloat {
            container.containerSize = NSSize(width: width, height: .greatestFiniteMagnitude)
            layout.ensureLayout(for: container)
            return ceil(layout.usedRect(for: container).height)
        }
    }
}

/// Turns a note's HTML into an attributed string that matches the app: the
/// system font at the user's text size (headings and inline sizes keep their
/// size relative to it), the system monospaced font for monospaced text, and
/// colors that follow light and dark mode.
@MainActor
enum NoteHTMLRenderer {
    static func attributedString(html: String, bodySize: CGFloat) -> NSAttributedString {
        // Base style: the importer would otherwise use Times 12.
        let document = """
        <meta charset="utf-8">
        <style>
        body { font-family: -apple-system, "Helvetica Neue"; font-size: \(bodySize)px; }
        h1 { font-size: 1.6em; } h2 { font-size: 1.3em; } h3 { font-size: 1.1em; }
        table { border-collapse: collapse; }
        td, th { border: 1px solid #c8c8c8; padding: 3px 6px; }
        </style>
        <body>\(cleaned(html))</body>
        """
        guard let data = document.data(using: .utf8),
              let imported = try? NSMutableAttributedString(
                  data: data,
                  options: [.documentType: NSAttributedString.DocumentType.html,
                            .characterEncoding: String.Encoding.utf8.rawValue],
                  documentAttributes: nil
              ) else {
            return NSAttributedString(string: html, attributes: [.font: NSFont.systemFont(ofSize: bodySize)])
        }
        adoptSystemFonts(imported)
        adoptDynamicColors(imported)
        trimTrailingNewlines(imported)
        return imported
    }

    /// Drops what the text view can't show: attachments (<object>) and any
    /// images left in the HTML (images are shown as their own blocks).
    private static func cleaned(_ html: String) -> String {
        var s = html
        for pattern in [#"<object\b[\s\S]*?</object>"#, #"<img\b[^>]*>"#] {
            s = s.replacingOccurrences(of: pattern, with: "", options: [.regularExpression, .caseInsensitive])
        }
        return s
    }

    /// The system font (SF) and the system monospaced font in place of the
    /// fonts the importer picks, keeping each run's size, bold and italic.
    private static func adoptSystemFonts(_ text: NSMutableAttributedString) {
        let all = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.font, in: all) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let traits = font.fontDescriptor.symbolicTraits
            let weight: NSFont.Weight = traits.contains(.bold) ? .bold : .regular
            var replacement = traits.contains(.monoSpace)
                ? NSFont.monospacedSystemFont(ofSize: font.pointSize, weight: weight)
                : NSFont.systemFont(ofSize: font.pointSize, weight: weight)
            if traits.contains(.italic) {
                replacement = NSFontManager.shared.convert(replacement, toHaveTrait: .italicFontMask)
            }
            text.addAttribute(.font, value: replacement, range: range)
        }
    }

    /// The importer writes plain text as fixed black, which disappears in
    /// dark mode. Black and near-black become the label color; real colors
    /// (and links, colored by the text view) stay.
    private static func adoptDynamicColors(_ text: NSMutableAttributedString) {
        let all = NSRange(location: 0, length: text.length)
        text.enumerateAttribute(.foregroundColor, in: all) { value, range, _ in
            guard let color = (value as? NSColor)?.usingColorSpace(.sRGB) else {
                text.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
                return
            }
            let isNeutralDark = max(color.redComponent, color.greenComponent, color.blueComponent) < 0.25
                && abs(color.redComponent - color.blueComponent) < 0.08
            if isNeutralDark {
                text.addAttribute(.foregroundColor, value: NSColor.labelColor, range: range)
            }
        }
    }

    /// Notes ends most runs with empty lines; the page spacing replaces them.
    private static func trimTrailingNewlines(_ text: NSMutableAttributedString) {
        while text.length > 0,
              let last = text.string.unicodeScalars.last,
              CharacterSet.whitespacesAndNewlines.contains(last) {
            text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
        }
    }
}
