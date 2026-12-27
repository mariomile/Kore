import SwiftUI

/// Beside the vault's map, what the open part of it is made of. Each row and
/// its place on the map light each other.
struct GraphPanel: View {
    static let width: CGFloat = 392

    /// What a row does to the page.
    struct Actions {
        let open: (GraphPart) -> Void
        let center: (String) -> Void
    }

    let board: GraphBoard
    let map: VaultMap
    let palette: MapPalette
    let actions: Actions

    var body: some View {
        PageScroll {
            VStack(alignment: .leading, spacing: MacTokens.space5) {
                switch board.scope {
                case .whole: EmptyView()
                case .group(let group): GroupSections(board: board, map: map, palette: palette, group: group, actions: actions)
                case .pair(let first, let second):
                    if let crossing = board.crossing { PairSections(board: board, map: map, palette: palette, names: [first, second].map { map.groups[$0].name }, crossing: crossing, actions: actions) }
                case .unlinked: UnlinkedSections(board: board, map: map, palette: palette, actions: actions)
                }
            }
            .padding(.leading, MacTokens.space2)
            .padding(.trailing, MacTokens.space4)
            .padding(.top, MacTokens.space2)
            .padding(.bottom, MacTokens.space8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .background(MacTokens.surface)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph.panel")
    }
}

/// How many notes have something in common.
private struct Share: Identifiable {
    let lens: MapLens
    let color: OptionColor?
    let count: Int
    var id: MapLens { lens }
}

private struct GroupSections: View {
    let board: GraphBoard
    let map: VaultMap
    let palette: MapPalette
    let group: Int
    let actions: GraphPanel.Actions
    @Environment(VaultStore.self) private var store

    var body: some View {
        let about = map.groups[group], linked = map.mostLinked(in: group), bonds = map.bonds(of: group)
        PanelHead(title: about.name, detail: "\(ContextSources.count(about.members.count)), \(MapScene.links(about.links)) between them. \(about.reason)")
        if !linked.isEmpty {
            GraphSection(title: "Most linked notes") {
                ShortList(items: linked, first: 5) { MapNoteRow(board: board, map: map, palette: palette, note: $0.note, trailing: $0.links.formatted(), center: actions.center) }
            }
        }
        GraphSection(title: "Linked groups") {
            if bonds.isEmpty { GraphWords("No links to other groups.") }
            ShortList(items: bonds.map { Tie(group: $0.other(than: group) ?? group, bond: $0) }, first: 4) { tie in
                GraphRow(title: map.groups[tie.group].name, face: .icon("Link"), trailing: tie.bond.links.formatted(), light: board.light(for: .bond(tie.bond.first, tie.bond.second), or: .group(tie.group))) {
                    actions.open(.pair(map.hub(of: group), map.hub(of: tie.group)))
                }
            }
        }
        GraphSection(title: "Folders in here") {
            let folders = VaultMap.tally(about.members) { map.notes[$0].folder }.map { Share(lens: .folder($0.key), color: nil, count: $0.count) }
            ShortList(items: folders, first: 3) { row($0, face: .icon("Folder")) }
        }
        GraphSection(title: "Types in here") {
            let types = palette.types(of: about.members).map { Share(lens: $0.entry.lens, color: $0.entry.color, count: $0.count) }
            ShortList(items: types, first: 3) { row($0, face: palette.kind == .type ? .dot(.graph($0.color)) : .icon("Hash")) }
        }
    }

    private struct Tie: Identifiable {
        let group: Int
        let bond: VaultMap.Bond
        var id: Int { group }
    }

    private func row(_ share: Share, face: GraphRow.Face) -> some View {
        GraphRow(title: share.lens.name(on: map, in: store), face: face, trailing: share.count.formatted(), isPicked: board.lens == share.lens) { board.toggle(share.lens) }
    }
}

private struct PairSections: View {
    let board: GraphBoard
    let map: VaultMap
    let palette: MapPalette
    let names: [String]
    let crossing: VaultMap.Crossing
    let actions: GraphPanel.Actions

    var body: some View {
        PanelHead(title: names.joined(separator: " and "), detail: "\(MapScene.links(crossing.links.count)) between them. These notes hold them together.")
        side(names[0], crossing.first)
        side(names[1], crossing.second)
    }

    private func side(_ name: String, _ notes: [VaultMap.Linked]) -> some View {
        GraphSection(title: name) {
            ShortList(items: notes, first: 6) { MapNoteRow(board: board, map: map, palette: palette, note: $0.note, trailing: $0.links.formatted(), center: actions.center) }
        }
    }
}

/// The notes nothing leads to, and what Kore would do with them.
private struct UnlinkedSections: View {
    let board: GraphBoard
    let map: VaultMap
    let palette: MapPalette
    let actions: GraphPanel.Actions
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @AppStorage(SemanticPrefs.key) private var semantic = true

    var body: some View {
        let model = session.vaultMaps.ideas, count = map.unlinked.count
        let offered = Set(model.ideas.map(\.id)), others = model.lone.filter { !offered.contains($0) }.compactMap(map.place).filter { map.degrees[$0] == 0 }.map(Lone.init)
        PanelHead(title: "Unlinked notes", detail: detail(count, missing: model.missing.count))
        if !model.ideas.isEmpty {
            GraphSection(title: "Kore has an idea") {
                ForEach(model.ideas) { idea in IdeaRow(idea: idea, light: map.place(of: idea.id).map { board.light(for: .note($0)) }, center: actions.center) }
            }
        }
        if !model.missing.first.isEmpty {
            GraphSection(title: "Names with no note yet") {
                ShortList(items: model.missing.first.map(Named.init), first: 5) { named in
                    GraphRow(title: named.name.name, face: .ring(MacTokens.textMuted), trailing: MapScene.links(named.name.links), isMissing: true,
                             menu: { [.button("Create note", icon: "Plus") { create(named.name.name) }] }, action: nil)
                }
            }
        }
        if !others.isEmpty {
            GraphSection(title: offered.isEmpty ? "Notes with no links" : "Other notes with no links") {
                ShortList(items: others, first: 6) {
                    MapNoteRow(board: board, map: map, palette: palette, note: $0.id, trailing: map.folderTitle(map.notes[$0.id].folder), center: actions.center)
                }
            }
        }
        // Last, so it draws nothing over the rows: the ideas are asked for once per map.
        Color.clear.frame(height: 0).task(id: map.id) { await model.load(map, in: store, byMeaning: semantic) }
    }

    private struct Named: Identifiable {
        let name: MissingName
        var id: String { name.name }
    }

    /// A note by its place on the map.
    private struct Lone: Identifiable { let id: Int }

    private func detail(_ count: Int, missing: Int) -> String {
        let notes = count == 0 ? "Every note has a link." : "\(ContextSources.count(count)) with no links, lit on the map."
        guard missing > 0 else { return notes }
        return notes + (missing == 1 ? " And 1 name that is linked but has no note yet." : " And \(missing.formatted()) names that are linked but have no note yet.")
    }

    private func create(_ name: String) {
        if let note = store.createLinkedNote(name) {
            session.notify(note.createdNotice)
        } else {
            session.notify("The note couldn’t be made", failed: true)
        }
    }
}

private struct IdeaRow: View {
    let idea: UnlinkedIdeas.Idea
    let light: GraphLight?
    let center: (String) -> Void
    @State private var isHovering = false

    var body: some View {
        let isLit = isHovering || light?.isLit() == true
        Button { center(idea.id) } label: { GraphIdeaLabel(title: idea.note.displayTitle, detail: idea.why, color: MacTokens.textMuted) }
            .buttonStyle(.korePlain)
            .rowFocusRing(radius: MacTokens.radiusMd)
            .frame(height: 46)
            .background(RoundedRectangle(cornerRadius: MacTokens.radiusMd, style: .continuous).fill(isLit ? MacTokens.surfaceHover : .clear).toneFade(isLit))
            .onPointer { inside in
                isHovering = inside
                light?.set(inside)
            }
            .accessibilityIdentifier("graph.idea")
    }
}

// MARK: - Parts

private struct PanelHead: View {
    let title: String
    let detail: String

    var body: some View {
        VStack(alignment: .leading, spacing: MacTokens.space1) {
            Text(title).font(MacTokens.font(MacTokens.textLg, .semibold)).foregroundStyle(MacTokens.text)
                .accessibilityAddTraits(.isHeader)
            Text(detail).font(MacTokens.row).foregroundStyle(MacTokens.textSecondary).lineSpacing(3)
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.leading, MacTokens.space2)
    }
}

private struct MapNoteRow: View {
    let board: GraphBoard
    let map: VaultMap
    let palette: MapPalette
    let note: Int
    let trailing: String
    let center: (String) -> Void

    var body: some View {
        let about = map.notes[note]
        GraphRow(title: about.title, face: .dot(.graph(palette.color(of: note))), trailing: trailing, isLocked: about.isPrivate, light: board.light(for: .note(note))) { center(about.path) }
    }
}

/// The first rows of a list, and more of them when asked. Never all of a
/// vault: the search finds the rest.
private struct ShortList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let first: Int
    @ViewBuilder let row: (Item) -> Row
    @State private var isLong = false
    private static var most: Int { 40 }

    var body: some View {
        BatchedRows(items: Array(items.prefix(isLong ? Self.most : first)), row: row)
        if !isLong, items.count > first {
            SettingsButton(title: "Show more", kind: .quiet) { withAnimation(MacTokens.snappy) { isLong = true } }
                .padding(.leading, MacTokens.space3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private extension GraphBoard {
    /// `other` lights the row too, and the row lights only `spot`.
    func light(for spot: MapSpot, or other: MapSpot? = nil) -> GraphLight {
        GraphLight(isLit: { self.spot.map { $0 == spot || $0 == other } ?? false }, set: { isOn in
            if isOn { self.light(spot) } else if self.spot == spot { self.light(nil) }
        })
    }
}
