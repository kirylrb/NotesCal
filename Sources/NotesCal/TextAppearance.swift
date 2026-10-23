import SwiftUI

/// Shared text-size preference. Use ⌘+ / ⌘- / ⌘0 (standard macOS text-size shortcuts).
@MainActor
final class TextAppearance: ObservableObject {
    private static let key = "notescal.bodyFontSize"
    private static let defaultSize: CGFloat = 14
    private static let minSize: CGFloat = 9
    private static let maxSize: CGFloat = 28

    @Published private(set) var bodyFontSize: CGFloat

    init() {
        let saved = UserDefaults.standard.object(forKey: Self.key) as? Double
        bodyFontSize = saved.map { CGFloat($0) } ?? Self.defaultSize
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
        let next = min(max(value, Self.minSize), Self.maxSize)
        guard next != bodyFontSize else { return }
        bodyFontSize = next
        UserDefaults.standard.set(Double(next), forKey: Self.key)
    }
}
