import SwiftUI

extension GraphColors {
    func key(_ tag: String?) -> GraphKey { option(tag) == nil ? .others : .tag(tag ?? "") }

    @MainActor func ink(_ tag: String?) -> Color { option(tag).map(MacTokens.optionDot) ?? MacTokens.textMuted }
}

/// One colour of the legend.
enum GraphKey: Hashable {
    case tag(String)
    case others
}

/// What the vault's map keeps in full: the notes with the typed words and the legend's picked colour.
struct GraphFilter: Equatable {
    var words = ""
    var key: GraphKey?
    var isOn: Bool { !words.isEmpty || key != nil }
}

/// Each colour with its tag, in the map's bottom corner; a click keeps only
/// its notes in full, another click brings back the rest.
struct GraphLegend: View {
    let colors: GraphColors
    @Binding var picked: GraphKey?

    var body: some View {
        HStack(spacing: 2) {
            ForEach(colors.entries) { entry in button(.tag(entry.tag), MacTokens.optionDot(entry.color), "#" + entry.tag) }
            button(.others, MacTokens.textMuted, "Everything else")
        }
        .font(MacTokens.meta)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph.legend")
    }

    private func button(_ key: GraphKey, _ color: Color, _ label: String) -> some View {
        GraphLegendButton(label: label, color: color, isPicked: picked == key) { picked = picked == key ? nil : key }
    }
}

private struct GraphLegendButton: View {
    let label: String
    let color: Color
    let isPicked: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(label).lineLimit(1).fixedSize()
            }
            .foregroundStyle(isPicked || isHovering ? MacTokens.text : MacTokens.textSecondary)
            .padding(.horizontal, MacTokens.space2)
            .frame(height: 24)
            .background(Capsule().fill(isPicked ? MacTokens.surfaceActive : isHovering ? MacTokens.surfaceHover : .clear).toneFade(isHovering))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { isHovering = $0 }
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }
}
