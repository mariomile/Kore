import AppKit
import SwiftUI

/// The vault as a map: its notes in the groups their links, folders and types
/// make, one line between two groups as wide as the links between them. A
/// click goes into a group, a line or a note; beside what is open, a panel
/// says what holds it together. A note goes to the centre of its own map
/// (NearGraphPage), ⌘-click opens it to the right.
struct GraphPage: View {
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @Environment(\.paneID) private var pane
    /// How the map around a note is read, so a click has it ready.
    @AppStorage(GraphPrefs.depth) private var depth = 1
    @AppStorage(GraphPrefs.tags) private var tags = false
    @AppStorage(GraphPrefs.daily) private var daily = false
    @AppStorage(GraphPrefs.color) private var color = MapPalette.Kind.type.rawValue
    @State private var board = GraphBoard { text, lettering in MainActor.assumeIsolated { MapPainter.width(text, lettering) } }
    @State private var size = CGSize.zero
    @State private var isArranging = false
    @State private var isUnreadable = false
    /// Under this the panel goes below the map.
    private static let wide: CGFloat = 760
    /// Under this the legend has no room beside the buttons at the map's bottom.
    private static let narrow: CGFloat = 320
    /// The controls along the map's bottom.
    private static let foot: CGFloat = 52

    var body: some View {
        VStack(spacing: 0) {
            VaultGraphHeader(board: board, go: go, center: { center($0) })
            ZStack(alignment: .topLeading) {
                Color.clear
                content
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
            .clipped()
        }
        .onChange(of: Laid(size: size, isWide: isWide), initial: true) { resize() }
        .onChange(of: session.route(in: pane), initial: true) { _, route in follow(route) }
        .onChange(of: store.noteTags) { tint() }
        .onChange(of: color) { tint() }
        // A page out of sight reads nothing; back in front it takes what changed meanwhile.
        .task(id: Reading(revision: store.revision, daily: daily, isFront: visibility.front)) { await read() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph.page")
    }

    private struct Laid: Equatable {
        let size: CGSize
        let isWide: Bool
    }

    private struct Reading: Hashable {
        let revision: Int
        let daily: Bool
        let isFront: Bool
    }

    private var isWide: Bool { size.width >= Self.wide }
    /// What is left of the map over the panel, where the panel goes below it.
    private var narrowHeight: CGFloat { min(300, size.height * 0.45) }

    private var covered: EdgeInsets {
        guard board.isOpen else { return EdgeInsets() }
        return isWide ? EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: GraphPanel.width) : EdgeInsets(top: 0, leading: 0, bottom: size.height - narrowHeight, trailing: 0)
    }

    private func resize() {
        guard size.width > 0, size.height > Self.foot else { return }
        let whole = CGSize(width: size.width, height: size.height - Self.foot)
        board.isStill = MacTokens.reduceMotion
        board.resize(.init(size: size, whole: whole, open: isWide ? CGSize(width: size.width - GraphPanel.width, height: whole.height) : CGSize(width: size.width, height: narrowHeight - 10)))
    }

    // MARK: Map

    @ViewBuilder private var content: some View {
        if let map = board.map, let palette = board.palette {
            if map.notes.isEmpty {
                EmptyState(icon: "Graph", title: "No notes yet", detail: "Notes show here as you write them, closer the more they are linked.").frame(maxHeight: .infinity)
            } else {
                GraphMapView(board: board, covered: covered, enter: enter, leave: leave)
                GraphControls(board: board, map: map, palette: palette, isWide: isWide, isNarrow: size.width < Self.narrow, isArranging: isArranging, go: go).padding(covered)
                if board.isOpen { panel(map, palette) }
            }
        } else if isUnreadable {
            EmptyState(icon: "Graph", title: "The map isn’t ready", detail: "Kore is still reading your notes. It shows here as soon as it is done.").frame(maxHeight: .infinity)
        } else {
            GraphLoading(title: "Arranging\u{2026}")
        }
    }

    private func panel(_ map: VaultMap, _ palette: MapPalette) -> some View {
        GraphPanel(board: board, map: map, palette: palette, actions: .init(open: { go($0) }, center: { center($0) }))
            .id(PanelID(scope: session.route(in: pane)))
            .frame(width: isWide ? GraphPanel.width : nil, height: isWide ? nil : size.height - narrowHeight)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: isWide ? .trailing : .bottom)
            .transition(MacTokens.reduceMotion ? .opacity : .move(edge: isWide ? .trailing : .bottom))
    }

    /// Another part starts at its top, with its lists short again.
    private struct PanelID: Hashable { let scope: MacRoute }

    // MARK: Going

    private func follow(_ route: MacRoute) {
        // The pane shows another page: the map waits as it was.
        let part: GraphPart?
        switch route {
        case .graph: part = nil
        case .graphPart(let open): part = open
        default: return
        }
        withAnimation(MacTokens.smooth) { board.show(part) }
    }

    private func go(_ part: GraphPart?) {
        let from = session.route(in: pane), to = part.map(MacRoute.graphPart) ?? .graph
        guard from != to else { return }
        // Only going back and forward finds a part as it was left.
        board.forgetView(of: part)
        session.go(to, in: pane, from: from)
    }

    private func enter(_ spot: MapSpot, keyed: Bool) {
        if case .note(let note) = spot, let map = board.map { center(map.notes[note].path, keyed: keyed) } else if let part = board.part(for: spot) { go(part) }
    }

    /// Escape: back to the whole vault, when something is open.
    private func leave() -> Bool {
        guard board.isOpen else { return false }
        go(nil)
        return true
    }

    /// The note at `path` goes to the centre, its neighbours gliding from where they are here.
    private func center(_ path: String, keyed: Bool = false) {
        if NSEvent.modifierFlags.contains(.command) { return session.openToTheRight(session.notePage(at: path)) }
        let route = session.route(in: pane), places = board.places()
        let options = Nearby.Options(twoSteps: depth > 1, tags: tags, daily: daily)
        session.graphWalk.prepare(path, options: options, style: visibility.split ? .beside : .page, in: store.vault, keyed: keyed) { [session, pane] in
            session.graphWalk.stand(places, in: pane)
            session.go(.localGraph(path), in: pane, from: route)
        }
    }

    // MARK: Reading

    /// Shows the map there is at once and takes the new one when it is ready.
    private func read() async {
        guard visibility.front else { return }
        if let known = session.vaultMaps.map(of: store, daily: daily) {
            take(known)
            // Notes being written change the vault every few moments.
            try? await Task.sleep(for: .milliseconds(400))
            guard !Task.isCancelled else { return }
        } else {
            isArranging = board.map != nil
        }
        let map = await session.vaultMaps.read(store, daily: daily)
        guard !Task.isCancelled else { return }
        isArranging = false
        isUnreadable = map == nil
        if let map { take(map) }
    }

    private func take(_ map: VaultMap) { board.take(map, palette: palette(for: map)) }

    private func tint() { if let map = board.map { board.tint(palette(for: map)) } }

    private func palette(for map: VaultMap) -> MapPalette { MapPalette(map, by: MapPalette.Kind(rawValue: color) ?? .type, noteTags: store.noteTags) }
}

/// What is open on the vault's map, and the way to anywhere in it.
private struct VaultGraphHeader: View {
    let board: GraphBoard
    let go: (GraphPart?) -> Void
    let center: (String) -> Void
    @Environment(VaultStore.self) private var store

    var body: some View {
        GraphHeader(steps: board.isOpen ? [.init(id: .whole, title: "Whole vault") { go(nil) }] : [], title: title, count: count,
                    search: .init(prompt: "Go to a note or group", empty: "No note or group with that name.", rows: found)) { VaultGraphOptions() }
    }

    private var title: String {
        guard let map = board.map else { return "Graph" }
        return switch board.scope {
        case .whole: "Graph"
        case .group(let group): map.groups[group].name
        case .pair(let first, let second): "\(map.groups[first].name) and \(map.groups[second].name)"
        case .unlinked: "Unlinked notes"
        }
    }

    private var count: String? {
        guard let map = board.map, !board.isOpen else { return nil }
        return "\(ContextSources.count(map.notes.count)), \(MapScene.links(map.links.links.count))"
    }

    /// Groups first, then notes; the newest notes until something is typed.
    private func found(_ query: String) -> [PickerChoice] {
        guard let map = board.map, !query.isEmpty else { return PickerChoice.notes(query, limit: RelationPicker.shown, in: store) { center($0.path) } }
        let groups = map.groups(named: query).prefix(3), notes = map.notes(named: query)
        var rows = groups.map { group in
            PickerChoice(id: "group:\(group)", section: "Groups", title: map.groups[group].name, face: .icon("Graph"), trailing: map.groups[group].members.count.formatted()) {
                go(.group(map.hub(of: group)))
            }
        }
        rows += notes.prefix(groups.isEmpty ? 6 : 4).map { note in
            let about = map.notes[note], folder = map.folderTitle(about.folder)
            return PickerChoice(id: about.path, section: groups.isEmpty ? nil : "Notes", title: about.title, face: .icon("Note"), trailing: folder.isEmpty ? nil : folder) { center(about.path) }
        }
        if notes.count > 1 {
            rows.append(PickerChoice(id: "light", title: "Light all \(notes.count.formatted()) on the map", face: .icon("Search")) { board.light(words: query) })
        }
        return rows
    }
}

/// Along the bottom of the map: what the colours are, the notes with no
/// links and the way back to all of it; at the top, what just happened.
private struct GraphControls: View {
    let board: GraphBoard
    let map: VaultMap
    let palette: MapPalette
    let isWide: Bool
    let isNarrow: Bool
    let isArranging: Bool
    let go: (GraphPart?) -> Void

    var body: some View {
        let isBare = board.isOpen && !isWide
        VStack(spacing: 0) {
            GraphNotice(words: board.notice, isArranging: isArranging)
            Spacer(minLength: 0)
            VStack(alignment: .leading, spacing: MacTokens.space1) {
                if !isBare, isNarrow { legend }
                HStack(alignment: .bottom, spacing: MacTokens.space3) {
                    if isBare || isNarrow { Spacer() } else { legend }
                    if !board.isOpen { GraphUnlinkedButton(isShort: !isWide) { go(.unlinked) } }
                    StripButton(icon: "Locate", help: "Show everything") { if !board.refit(), board.isOpen { go(nil) } }
                        .floatingPill()
                        .accessibilityIdentifier("graph.fit")
                }
            }
            .padding(.leading, MacTokens.space6)
            .padding(.trailing, MacTokens.space5)
            .padding(.bottom, MacTokens.space4)
            .background(alignment: .bottom) {
                // The dots go out under the words instead of crossing them.
                if !isBare {
                    LinearGradient(colors: [MacTokens.surface.opacity(0), MacTokens.surface], startPoint: .top, endPoint: .bottom)
                        .frame(height: 72)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var legend: some View { GraphLegend(board: board, map: map, palette: palette).padding(.bottom, MacTokens.space1) }
}

/// The way to the notes nothing leads to.
private struct GraphUnlinkedButton: View {
    /// A narrow page has room for the icon only.
    let isShort: Bool
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Group {
            if isShort {
                StripButton(icon: "Link", help: "Unlinked notes", action: action)
            } else {
                Button(action: action) {
                    HStack(spacing: 6) {
                        KoreIcon(name: "Link", size: 14)
                        Text("Unlinked notes").font(MacTokens.control).fixedSize()
                    }
                    .foregroundStyle(isHovering ? MacTokens.text : MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space2)
                    .frame(height: 28)
                    .background(Capsule().fill(isHovering ? MacTokens.surfaceHover : .clear).toneFade(isHovering))
                    .contentShape(Capsule())
                }
                .buttonStyle(.korePlain)
                .onPointer { isHovering = $0 }
            }
        }
        .floatingPill()
        .accessibilityIdentifier("graph.unlinked")
    }
}

/// A word over the map: what a search lit, or that the notes are finding their places.
private struct GraphNotice: View {
    let words: String?
    let isArranging: Bool
    @State private var isLate = false

    var body: some View {
        let shown = words ?? (isArranging && isLate ? "Arranging…" : nil)
        ZStack {
            if let shown {
                Text(shown).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
                    .padding(.horizontal, MacTokens.space3)
                    .frame(height: 28)
                    .floatingPill(0)
                    .transition(.opacity)
                    .accessibilityIdentifier("graph.notice")
            }
        }
        .animation(MacTokens.snappy, value: shown)
        .padding(.top, MacTokens.space3)
        .task(id: isArranging) {
            isLate = false
            // Most maps are ready before a word could be read.
            guard isArranging, (try? await Task.sleep(for: .milliseconds(120))) != nil else { return }
            isLate = true
        }
    }
}
