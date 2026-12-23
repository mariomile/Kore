import SwiftUI

/// What a graph's dots mean: the five tags most notes start with keep one
/// colour each, in order, and every other note is grey. The whole vault's
/// map and a note's own share them, so a tag never changes colour between.
struct GraphColors: Equatable {
    struct Entry: Equatable, Identifiable {
        let tag: String
        let color: OptionColor
        var id: String { tag }
    }

    let entries: [Entry]
    private static let palette: [OptionColor] = [.red, .amber, .blue, .green, .pink]

    init(noteTags: [String: [String]] = [:]) {
        var counts: [String: Int] = [:]
        for tag in noteTags.values.lazy.compactMap(\.first) { counts[tag, default: 0] += 1 }
        let ranked = counts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        entries = zip(ranked, Self.palette).map { Entry(tag: $0.key, color: $1) }
    }

    /// The colour a note whose first tag is `tag` shows with, nil for grey.
    func option(_ tag: String?) -> OptionColor? { entries.first { $0.tag == tag }?.color }

    @MainActor func ink(_ tag: String?) -> Color { option(tag).map(MacTokens.optionDot) ?? MacTokens.textMuted }
}

/// Each colour with its tag, in the map's bottom corner.
struct GraphLegend: View {
    let colors: GraphColors

    var body: some View {
        HStack(spacing: MacTokens.space4) {
            ForEach(colors.entries) { entry in key(MacTokens.optionDot(entry.color), "#" + entry.tag) }
            key(MacTokens.textMuted, "Everything else")
        }
        .font(MacTokens.meta)
        .foregroundStyle(MacTokens.textSecondary)
        .accessibilityElement(children: .combine)
    }

    private func key(_ color: Color, _ label: String) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(label).lineLimit(1).fixedSize()
        }
    }
}

/// A named switch in a page's header.
struct HeaderSwitch: View {
    let title: String
    @Binding var on: Bool

    var body: some View {
        Toggle(isOn: $on) { Text(title).font(MacTokens.control).foregroundStyle(MacTokens.text) }
            .toggleStyle(.switch)
            .controlSize(.mini)
            .tint(MacTokens.accent)
            .fixedSize()
    }
}
