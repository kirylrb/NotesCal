import SwiftUI
import AppKit

/// Shared text-size preference. Use ⌘+ / ⌘- / ⌘0 (standard macOS text-size shortcuts).
/// It sizes all text in the app: `bodyFontSize` for titles and note text,
/// and `scale` for every other style (see `scaledFont`).
@MainActor
final class TextAppearance: ObservableObject {
    private static let key = "notescal.bodyFontSize"
    private static let defaultSize: CGFloat = 14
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

extension Font.TextStyle {
    /// The style's size on macOS at the default text size. SwiftUI's text
    /// styles don't follow a size setting on the Mac, so fonts are built from
    /// these sizes times `textScale`.
    var pointSize: CGFloat {
        let style: NSFont.TextStyle = switch self {
        case .largeTitle: .largeTitle
        case .title: .title1
        case .title2: .title2
        case .title3: .title3
        case .headline: .headline
        case .subheadline: .subheadline
        case .callout: .callout
        case .footnote: .footnote
        case .caption: .caption1
        case .caption2: .caption2
        default: .body
        }
        return NSFont.preferredFont(forTextStyle: style).pointSize
    }

    /// The style's own weight (only the headline is bold on macOS).
    var weight: Font.Weight { self == .headline ? .bold : .regular }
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
    func scaledFont(_ style: Font.TextStyle, weight: Font.Weight? = nil, monospacedDigit: Bool = false) -> some View {
        modifier(ScaledFont(size: style.pointSize, weight: weight ?? style.weight, monospacedDigit: monospacedDigit))
    }

    /// A fixed size (in points at the default text size) that follows the
    /// user's text size; for symbols drawn next to text.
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
