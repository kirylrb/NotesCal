import SwiftUI

extension String {
    /// Trimmed; `nil` when empty after trimming.
    var nilIfBlank: String? {
        let t = trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? nil : t
    }

    var trimmed: String {
        trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

extension Sequence {
    /// Sorted by a name, as Finder sorts: case-insensitive, locale-aware.
    func sorted(byName name: (Element) -> String) -> [Element] {
        sorted { name($0).localizedCaseInsensitiveCompare(name($1)) == .orderedAscending }
    }
}

extension UserDefaults {
    /// The stored value, or `fallback` when there is none (or it has another type).
    func value<T>(forKey key: String, default fallback: T) -> T {
        object(forKey: key) as? T ?? fallback
    }

    /// A Codable value stored as JSON data.
    func decoded<T: Decodable>(_ type: T.Type, forKey key: String) -> T? {
        data(forKey: key).flatMap { try? JSONDecoder().decode(type, from: $0) }
    }

    func setEncoded<T: Encodable>(_ value: T, forKey key: String) {
        set(try? JSONEncoder().encode(value), forKey: key)
    }
}

extension View {
    /// Accent-tinted rounded highlight behind a drop target while a drag is over it.
    /// Drawn `outset` points outside the view so its content doesn't shift.
    func dropHighlight(_ isOn: Bool, outset: CGFloat) -> some View {
        background {
            if isOn {
                RoundedRectangle(cornerRadius: 6)
                    .fill(Color.accentColor.opacity(0.15))
                    .padding(-outset)
            }
        }
    }
}

extension Comparable {
    func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}

extension View {
    /// Liquid Glass button on macOS 26+, the closest classic style before it.
    /// The compiler check lets older toolchains (the newest one on macOS 14 has
    /// no Liquid Glass) still build the app.
    @ViewBuilder
    func glassButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            buttonStyle(.glass)
        } else {
            buttonStyle(.bordered)
        }
        #else
        buttonStyle(.bordered)
        #endif
    }

    /// Prominent Liquid Glass button on macOS 26+, bordered-prominent before it.
    @ViewBuilder
    func glassProminentButtonStyle() -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26.0, *) {
            buttonStyle(.glassProminent)
        } else {
            buttonStyle(.borderedProminent)
        }
        #else
        buttonStyle(.borderedProminent)
        #endif
    }
}

/// Hairline under a column's toolbar. The timeline hides the system toolbar
/// background (and with it the system's separator, which also started a few
/// points left of the column), so each column draws its own, exactly as wide
/// as the column.
private struct ToolbarSeparator: View {
    @Environment(\.displayScale) private var displayScale

    var body: some View {
        Rectangle()
            .fill(Color(nsColor: .separatorColor))
            .frame(maxWidth: .infinity)
            .frame(height: 1 / displayScale)
            .allowsHitTesting(false)
    }
}

extension View {
    /// A hairline along the top edge, just under the toolbar.
    func toolbarSeparator() -> some View {
        overlay(alignment: .top) { ToolbarSeparator() }
    }

    /// Paints the toolbar area above this column in the timeline's background
    /// color, so the whole top bar reads as one band across both columns, and
    /// keeps the column's content from scrolling up under the toolbar (which
    /// has no background of its own; see TimelineList).
    func toolbarBand() -> some View {
        clipped()
            .background(alignment: .top) {
                GeometryReader { geo in
                    Color(nsColor: .textBackgroundColor)
                        .frame(height: geo.safeAreaInsets.top)
                        .offset(y: -geo.safeAreaInsets.top)
                }
            }
    }
}
