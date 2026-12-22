import SwiftUI

/// A ` ```collection ` fence on its own lines, as the styler hands it over:
/// the body the fence holds, what it asks for, the room it takes.
final class MacEmbedBlock: NSObject {
    let body: String
    let fence: CollectionFence
    let height: CGFloat
    init(body: String, fence: CollectionFence, height: CGFloat) { self.body = body; self.fence = fence; self.height = height }

    /// Rows the card shows before "Open".
    static let preview = 8
    static let headerHeight: CGFloat = 44
    static let rowHeight: CGFloat = 32
    static let footHeight: CGFloat = 36

    /// The room a card with `rows` rows takes.
    static func height(rows: Int) -> CGFloat {
        headerHeight + CGFloat(max(1, min(rows, preview))) * rowHeight + footHeight
    }
}

/// What a collection fence picks: its type, and its notes (the tag's, or a
/// definition note's sources, as the iPhone card reads them).
@MainActor enum CollectionEmbedSource {
    static func resolve(_ fence: CollectionFence, in store: VaultStore, session: MacSession) -> (type: NoteType?, title: String, notes: [NoteSummary]) {
        func type(_ tag: String) -> NoteType? {
            let key = NoteType.fold(tag)
            return store.types.first { $0.key == key }
        }
        func bare(_ link: String) -> String { link.replacingOccurrences(of: #"^\[\[|\]\]$"#, with: "", options: .regularExpression) }
        var tags: [String] = [], include: [String] = [], exclude: [String] = []
        var title = ""
        switch fence.selection {
        case .tag(let tag):
            tags = [tag]
            title = type(tag)?.name ?? "#" + tag
        case .definition(let reference):
            title = bare(reference).components(separatedBy: "|")[0]
            if let note = session.linkedNote(bare(reference)), let text = try? store.vault.read(note.path),
               let head = NoteText.splitFrontmatter(text).0,
               let kore = TypeYAML.parse(head)["kore"] as? [String: Any],
               let sources = kore["sources"] as? [String: Any] {
                func list(_ key: String) -> [String] { (sources[key] as? [Any] ?? []).map { "\($0)" } }
                tags = list("tags").map { $0.hasPrefix("#") ? String($0.dropFirst()) : $0 }
                include = list("include"); exclude = list("exclude")
            }
        }
        var seen = Set<String>()
        var notes: [NoteSummary] = []
        for tag in tags {
            for note in store.notes(ofType: NoteType.fold(tag)) where seen.insert(note.path).inserted { notes.append(note) }
        }
        for link in include {
            if let note = session.linkedNote(bare(link)), seen.insert(note.path).inserted { notes.append(note) }
        }
        let out = Set(exclude.compactMap { session.linkedNote(bare($0))?.path })
        return (tags.lazy.compactMap(type).first, title, notes.filter { !out.contains($0.path) })
    }
}

/// The fence drawn as a live view of its notes (editor/collection-embed):
/// the type and its count, the first rows with their fields, Open for the
/// whole collection, the code button to edit the fence as typed.
struct CollectionEmbedCard: View {
    let block: MacEmbedBlock
    let edit: () -> Void
    @Environment(VaultStore.self) private var store
    @Environment(MacSession.self) private var session
    @State private var values: [String: [String: FrontmatterValue]] = [:]

    var body: some View {
        let source = CollectionEmbedSource.resolve(block.fence, in: store, session: session)
        let properties = source.type?.properties ?? []
        let lens = block.fence.lens
        let typed = source.notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let rows = TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        let shown = Array(properties.filter { !block.fence.hidden.contains($0.key) }.prefix(3))
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: MacTokens.space2) {
                if let type = source.type { TypeGlyph(type: type, size: 16) } else { KoreIcon(name: "Sym-database", size: 16).foregroundStyle(MacTokens.textSecondary) }
                Text(source.title).font(MacTokens.headline).foregroundStyle(MacTokens.text).lineLimit(1)
                Text("\(rows.count)").font(MacTokens.secondary).foregroundStyle(MacTokens.textMuted).monospacedDigit()
                Spacer(minLength: 0)
                Button(action: edit) {
                    KoreIcon(name: "Code", size: 14).foregroundStyle(MacTokens.textMuted)
                        .frame(width: 28, height: 28).contentShape(Rectangle())
                }
                .buttonStyle(.korePlain)
                .iconHelp("Edit the embed as typed")
            }
            .frame(height: MacEmbedBlock.headerHeight)
            .padding(.horizontal, MacTokens.space3)
            if rows.isEmpty {
                Text("No notes yet").font(MacTokens.row).foregroundStyle(MacTokens.textMuted)
                    .frame(height: MacEmbedBlock.rowHeight).padding(.horizontal, MacTokens.space3)
            }
            ForEach(rows.prefix(MacEmbedBlock.preview)) { row in
                EmbedRow(row: row, properties: shown)
            }
            HStack {
                Button {
                    if let type = source.type { session.go(.type(type.key)) }
                } label: {
                    Text(rows.count > MacEmbedBlock.preview ? "Open all \(rows.count)" : "Open")
                        .font(MacTokens.control).foregroundStyle(MacTokens.textSecondary)
                }
                .buttonStyle(.korePlain)
                .disabled(source.type == nil)
                Spacer(minLength: 0)
            }
            .frame(height: MacEmbedBlock.footHeight)
            .padding(.horizontal, MacTokens.space3)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(MacTokens.surfaceApp))
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .task(id: source.notes.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = source.notes.map(\.path)
            values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
        }
    }
}

private struct EmbedRow: View {
    let row: TypeRow
    let properties: [SchemaProperty]
    @Environment(MacSession.self) private var session
    @State private var hovering = false

    var body: some View {
        HStack(spacing: MacTokens.space3) {
            Text(row.note.displayTitle).font(MacTokens.row).foregroundStyle(MacTokens.text).lineLimit(1)
                .frame(minWidth: 80, maxWidth: .infinity, alignment: .leading)
                .layoutPriority(1)
            ForEach(properties, id: \.key) { property in
                CollectionCell(value: row.values[property.key], property: property)
                    .lineLimit(1)
                    .frame(minWidth: 0, maxWidth: min(CollectionCell.width(property.type), 130), alignment: .leading)
                    .clipped()
            }
        }
        .padding(.horizontal, MacTokens.space3)
        .frame(height: MacEmbedBlock.rowHeight)
        .background(RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous)
            .fill(hovering ? MacTokens.surfaceHover : .clear).padding(.horizontal, MacTokens.space1))
        .contentShape(Rectangle())
        .onHover { hovering = $0 }
        .onTapGesture { session.go(.note(row.note.path)) }
    }
}
