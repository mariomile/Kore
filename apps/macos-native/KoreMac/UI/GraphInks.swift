import SwiftUI

extension GraphColors {
    @MainActor func ink(_ tag: String?) -> Color { .graph(option(tag)) }
}

extension Color {
    /// A colour of the Graph's legend; nil is everything else.
    @MainActor static func graph(_ color: OptionColor?) -> Color { color.map(MacTokens.optionDot) ?? MacTokens.textMuted }
}

extension MapLens {
    /// Its name on the page: a type's own, else the tag as it is written.
    @MainActor func name(on map: VaultMap, in store: VaultStore) -> String {
        switch self {
        case .tag(let tag?): store.types.first { $0.key == tag }?.name ?? "#" + tag
        case .tag(nil): "Everything else"
        case .folder(let folder?): folder.isEmpty ? "No folder" : map.folderTitle(folder)
        case .folder(nil): "Other folders"
        case .words(let words): words
        case .unlinked: "Unlinked notes"
        }
    }
}

/// Each colour with what it stands for, in the map's bottom corner; a click
/// keeps only its notes in full, another click brings back the rest.
struct GraphLegend: View {
    let board: GraphBoard
    let map: VaultMap
    let palette: MapPalette
    @Environment(VaultStore.self) private var store

    var body: some View {
        ChipFlow(spacing: 2) {
            ForEach(palette.entries) { entry in
                GraphLegendButton(label: entry.lens.name(on: map, in: store), color: .graph(entry.color), isPicked: board.lens == entry.lens) { board.toggle(entry.lens) }
            }
        }
        .font(MacTokens.meta)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph.legend")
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
