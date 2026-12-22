import SwiftUI

/// A type's notes one under the other, whole titles first: a day at the
/// right, the other fields under it. Groups pin their head while their notes
/// scroll by.
struct TypeList: View {
    let plot: TypeTablePlot
    let actions: TypeRowActions
    @Environment(VaultStore.self) private var store

    private struct Stretch: Identifiable {
        let lane: BoardLane?
        let folded: Bool
        var rows: [TypeRow]
        var id: String { lane?.id ?? "" }
    }

    private var stretches: [Stretch] {
        plot.lines.reduce(into: []) { stretches, line in
            switch line {
            case .group(let lane, let folded): stretches.append(Stretch(lane: lane, folded: folded, rows: []))
            case .note(let row):
                if stretches.isEmpty { stretches.append(Stretch(lane: nil, folded: false, rows: [])) }
                stretches[stretches.count - 1].rows.append(row)
            }
        }
    }

    var body: some View {
        let columns = plot.columns.map(\.property)
        LazyVStack(alignment: .leading, spacing: 0, pinnedViews: .sectionHeaders) {
            ForEach(stretches) { stretch in
                Section {
                    ForEach(stretch.rows) { row in
                        Button { actions.open(row.note) } label: {
                            TypeListRow(row: row, columns: columns, finished: plot.finished.contains(row.id))
                        }
                        .buttonStyle(KorePressStyle())
                        .typeRowMenu(row, plot: plot, actions: actions, store: store)
                        .padding(.horizontal, Tokens.space2)
                        .accessibilityLabel(row.note.displayTitle)
                        .accessibilityIdentifier("list-\(row.note.displayTitle)")
                    }
                } header: {
                    if let lane = stretch.lane, let grouping = plot.grouping {
                        TypeGroupHead(lane: lane, folded: stretch.folded, toggle: { actions.toggle(lane) }, add: { actions.add(lane, grouping) })
                            .padding(.top, Tokens.space2)
                            .background(Color(token: Tokens.surfaceApp))
                    }
                }
            }
        }
    }
}

/// One note of a list.
struct TypeListRow: View {
    let row: TypeRow
    let columns: [SchemaProperty]
    let finished: Bool
    @Environment(VaultStore.self) private var store

    var body: some View {
        let parts = TypeTableModel.listParts(row, columns)
        HStack(alignment: .top, spacing: Tokens.space3) {
            cover
            VStack(alignment: .leading, spacing: Tokens.space1) {
                HStack(alignment: .firstTextBaseline, spacing: Tokens.space3) {
                    Text(row.note.displayTitle)
                        .font(.kore(.row, .medium))
                        .foregroundStyle(Color(token: Tokens.text))
                        .multilineTextAlignment(.leading)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let day = parts.day {
                        TypeValue(row: row, property: day, finished: finished, role: .secondary).fixedSize()
                    }
                }
                if let prose = parts.prose {
                    Text(TypeTable.text(row.values[prose.key], prose.type))
                        .font(.kore(.control))
                        .foregroundStyle(Color(token: Tokens.textSecondary))
                        .multilineTextAlignment(.leading)
                        .lineLimit(3)
                }
                if !parts.rest.isEmpty {
                    FlowLayout(spacing: Tokens.space2) {
                        ForEach(parts.rest, id: \.key) { property in
                            if property.type == "checkbox" {
                                Label(property.name, image: "CheckCircle-s")
                                    .font(.kore(.secondary))
                                    .foregroundStyle(Color(token: Tokens.textSecondary))
                            } else {
                                TypeValue(row: row, property: property, finished: finished, role: .secondary)
                            }
                        }
                    }
                }
            }
        }
        .padding(.horizontal, Tokens.space2)
        .padding(.vertical, 10)
        .contentShape(Rectangle())
    }

    /// The note's own `cover:`, when it has one.
    @ViewBuilder private var cover: some View {
        if let source = row.values["cover"]?.text, !source.isEmpty {
            CoverThumbnail(source: TypeLens.linkLabel(source), vault: store.vault)
        }
    }
}

/// A small upright cover, read off the main thread; its place is kept from
/// the start, so the row never moves.
private struct CoverThumbnail: View {
    let source: String
    let vault: Vault
    @State private var image: UIImage?

    nonisolated private static let size = CGSize(width: 42, height: 60)

    var body: some View {
        RoundedRectangle(cornerRadius: Tokens.radiusMd, style: .continuous)
            .fill(Color(token: Tokens.surfaceHover))
            .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
            .frame(width: Self.size.width, height: Self.size.height)
            .clipShape(RoundedRectangle(cornerRadius: Tokens.radiusMd, style: .continuous))
            .accessibilityHidden(true)
            .task(id: source) {
                let source = source, vault = vault, width = Self.size.width
                image = await Task.detached(priority: .userInitiated) {
                    CardPreviews.shared.picture(source, vault: vault, width: width)
                }.value
            }
    }
}
