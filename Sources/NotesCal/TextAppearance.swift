import SwiftUI

/// Shared text-size preference. Use ⌘+ / ⌘- / ⌘0 (standard macOS text-size shortcuts).
@MainActor
final class TextAppearance: ObservableObject {
    private static let key = "notescal.bodyFontSize"
    private static let defaultSize: CGFloat = 14
    private static let sizeRange: ClosedRange<CGFloat> = 9...28

    @Published private(set) var bodyFontSize: CGFloat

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
