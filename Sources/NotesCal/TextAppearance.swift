import SwiftUI
import AppKit

/// Shared text-size preference. Use ⌘+ / ⌘- / ⌘0 (standard macOS text-size shortcuts).
/// It sizes all text in the app: `bodyFontSize` for titles and note text,
/// and `scale` for every other style (see `scaledFont`).
@MainActor
final class TextAppearance: ObservableObject {
    private static let key = "notescal.bodyFontSize"
    nonisolated static let defaultSize: CGFloat = 14
    private static let sizeRange: ClosedRange<CGFloat> = 9...28

    @Published private(set) var bodyFontSize: CGFloat

    /// How much bigger or smaller than the default all text is (1 at the default).
    var scale: CGFloat { bodyFontSize / Self.defaultSize }

    init() {
        bodyFontSize = CGFloat(UserDefaults.standard.value(forKey: Self.key, default: Double(Self.defaultSize)))
    }

    func increase() {
        setSize(bodyFontSize + 1)
    }

    func decrease() {
        setSize(bodyFontSize - 1)
    }

    func reset() {
        setSize(Self.defaultSize)
    }

    private func setSize(_ value: CGFloat) {
        let next = value.clamped(to: Self.sizeRange)
        guard next != bodyFontSize else { return }
        bodyFontSize = next
        UserDefaults.standard.set(Double(next), forKey: Self.key)
    }
}

// MARK: - Scaled fonts

private struct TextScaleKey: EnvironmentKey {
    static let defaultValue: CGFloat = 1
}

extension EnvironmentValues {
    /// The user's text size as a factor of the default (see `TextAppearance.scale`).
    var textScale: CGFloat {
        get { self[TextScaleKey.self] }
        set { self[TextScaleKey.self] = newValue }
    }
}

/// The app's type scale. All text uses one of these three sizes, so the
/// timeline, detail pane and sidebar read as one set:
/// - `title`: the big title of the selected item (26 pt, bold);
/// - `body` and `heading`: item titles, note text, sidebar rows, day names
///   and section headings (14 pt, the user's text size; headings in bold);
/// - `secondary`: times, places, dates, counts, list names and hints (11 pt).
/// Sizes are at the default text size; ⌘+ / ⌘- scale them all together.
enum TextRole {
    case title, heading, body, secondary

    var pointSize: CGFloat {
        switch self {
        case .title: return 26
        case .heading, .body: return TextAppearance.defaultSize
        case .secondary: return 11
        }
    }

    var weight: Font.Weight {
        switch self {
        case .title, .heading: return .bold
        case .body, .secondary: return .regular
        }
    }
}

private struct ScaledFont: ViewModifier {
    @Environment(\.textScale) private var scale
    let size: CGFloat
    let weight: Font.Weight
    let monospacedDigit: Bool

    func body(content: Content) -> some View {
        let font = Font.system(size: size * scale, weight: weight)
        return content.font(monospacedDigit ? font.monospacedDigit() : font)
    }
}

extension View {
    /// A text style at the user's text size (⌘+ / ⌘-).
    func scaledFont(_ role: TextRole, weight: Font.Weight? = nil, monospacedDigit: Bool = false) -> some View {
        modifier(ScaledFont(size: role.pointSize, weight: weight ?? role.weight, monospacedDigit: monospacedDigit))
    }

    /// A fixed size (in points at the default text size) that follows the
    /// user's text size; only for symbols drawn next to text, never for text
    /// (text uses a `TextRole`).
    func scaledFont(size: CGFloat, weight: Font.Weight = .regular) -> some View {
        modifier(ScaledFont(size: size, weight: weight, monospacedDigit: false))
    }

    /// Applies the user's text size to a whole window: text without a font
    /// of its own gets the body style at that size, and `scaledFont` inside
    /// scales from it.
    func textScale(_ appearance: TextAppearance) -> some View {
        scaledFont(.body).environment(\.textScale, appearance.scale)
    }
}
