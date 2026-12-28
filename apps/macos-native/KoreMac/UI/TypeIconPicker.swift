import SwiftUI

/// A type's icon as the vault holds it: a symbol, an old emoji, or the `#`.
struct TypeIconGlyph: View {
    let icon: String?
    var size: CGFloat = 20

    var body: some View {
        if let symbol = icon.flatMap(NoteType.asset(ofIcon:)) {
            KoreIcon(name: symbol, size: size).foregroundStyle(MacTokens.textSecondary)
        } else if let icon {
            Text(icon).font(.system(size: size + 2))
        } else {
            KoreIcon(name: "Hash", size: size).foregroundStyle(MacTokens.textMuted)
        }
    }
}

/// The icon picker (icon-picker-panel.tsx): the app's symbols with a search,
/// and Remove icon while one is set. Values are `icon:<name>`.
struct TypeIconPopover: View {
    let current: String?
    /// The logo the type carries by itself: picking it stores no icon.
    let logo: String?
    let pick: (String?) -> Void
    @State private var query = ""
    private let columns = Array(repeating: GridItem(.fixed(36), spacing: MacTokens.space1), count: 8)

    var body: some View {
        let shown = TagSymbols.all.filter { query.trimmingCharacters(in: .whitespaces).isEmpty || $0.name.contains(query.trimmingCharacters(in: .whitespaces).lowercased()) || $0.hint.lowercased().contains(query.trimmingCharacters(in: .whitespaces).lowercased()) }
        VStack(alignment: .leading, spacing: MacTokens.space3) {
            HStack(spacing: MacTokens.space2) {
                FilterField(text: $query, placeholder: "Search icons", width: nil)
                if current != nil {
                    Button { pick(nil) } label: {
                        Text("Remove icon").font(MacTokens.font(MacTokens.textXs, .medium)).foregroundStyle(MacTokens.destructive)
                            .fixedSize()
                            .padding(.horizontal, MacTokens.space3).frame(height: 28)
                            .background(Capsule().fill(MacTokens.surfaceHover))
                    }
                    .buttonStyle(.korePlain)
                }
            }
            ScrollView {
                LazyVGrid(columns: columns, spacing: MacTokens.space1) {
                    ForEach(shown, id: \.name) { symbol in
                        let stored = "icon:" + symbol.name
                        IconCell(name: symbol.name, hint: symbol.hint, selected: stored == current ?? logo) { pick(stored == logo ? nil : stored) }
                    }
                }
                if shown.isEmpty {
                    Text("No icon matches.").font(MacTokens.meta).foregroundStyle(MacTokens.textMuted)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .frame(height: 260)
        }
        // Eight cells and their gaps, between the insets.
        .popoverCard(width: 316 + 2 * MacTokens.space3)
        .accessibilityIdentifier("type-icon-picker")
    }
}

private struct IconCell: View {
    let name: String
    let hint: String
    let selected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            KoreIcon(name: "Sym-" + name, size: 18)
                .foregroundStyle(selected ? MacTokens.text : MacTokens.textSecondary)
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
                    .fill(selected ? MacTokens.surfaceActive : hovering ? MacTokens.surfaceHover : .clear))
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { hovering = $0 }
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
