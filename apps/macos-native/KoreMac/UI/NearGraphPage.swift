import AppKit
import SwiftUI

/// The Graph around one note: a map of the notes near it and, beside it, the
/// same notes by relation, where relations are named, added and removed. A
/// click walks to a note, ⌘-click opens it to the right, the note in the
/// middle opens itself; Whole vault goes back to the map of everything.
struct NearGraphPage: View {
    let path: String
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @Environment(\.paneID) private var pane
    /// 2 for the notes linked with those on the map.
    @AppStorage("kore.mac.localGraph.depth") private var depth = 1
    @AppStorage("kore.mac.localGraph.tags") private var tags = false
    @AppStorage("kore.mac.graphDaily") private var daily = false
    @AppStorage(SemanticPrefs.key) private var semantic = true
    @State private var model = NearGraphModel()
    @State private var colors = GraphColors()
    @State private var size: CGSize = .zero
    private static let listWidth: CGFloat = 384
    /// Under this the list goes below the map.
    private static let wide: CGFloat = 760
    private static let mapHeight: CGFloat = 300

    var body: some View {
        VStack(spacing: 0) {
            NearGraphHeader(path: path, model: model, walk: walk)
            content
        }
        .onAppear {
            colors = GraphColors(noteTags: store.noteTags)
            if let near = session.graphWalk.take(path, options: options) { model.start(with: near) }
        }
        .task(id: Reading(request: request, isFront: isReady)) {
            guard isReady else { return }
            await model.load(request, vault: store.vault)
            colors = GraphColors(noteTags: store.noteTags)
        }
        .onChange(of: store.noteTags) { colors = GraphColors(noteTags: store.noteTags) }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("graph.page")
    }

    /// A page out of sight reads nothing until it is back.
    private struct Reading: Hashable {
        let request: NearGraphModel.Request
        let isFront: Bool
    }

    private var options: Nearby.Options { .init(twoSteps: depth > 1, tags: tags, daily: daily) }
    private var request: NearGraphModel.Request { .init(path: path, options: options, style: style, meaning: semantic, revision: store.revision) }
    /// In front, and as wide as it will be: the map's style depends on it.
    private var isReady: Bool { visibility.front && size.width > 0 }
    private var isWide: Bool { size.width >= Self.wide }
    private var style: NearMap.Style { isWide ? .page : .beside }

    @ViewBuilder private var content: some View {
        if let near = model.near {
            let layout = isWide ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
            ScrollViewReader { scroller in
                layout {
                    NearMapPane(model: model, near: near, tag: tags ? store.noteTags[path]?.first : nil, style: style, colors: colors, pane: pane,
                                walk: walk, open: { openNote(path) }) { row in withAnimation(MacTokens.smooth) { scroller.scrollTo(row, anchor: .center) } }
                        .frame(height: isWide ? nil : min(Self.mapHeight, size.height * 0.45))
                    NearGraphList(model: model, near: near, tag: tags ? store.noteTags[path]?.first : nil, colors: colors, isMeaningOn: semantic,
                                  walk: walk, open: openNote, showDays: { daily = true }, turnMeaningOn: turnMeaningOn)
                        .frame(width: isWide ? Self.listWidth : nil)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        } else if model.isGone {
            EmptyState(icon: "Graph", title: "This note is no longer here", detail: "It was moved or deleted.")
                .frame(maxHeight: .infinity)
        } else {
            GraphLoading().onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        }
    }

    // MARK: Going

    /// The note at `next` goes to the centre; with ⌘ it opens to the right.
    private func walk(_ next: String) { walk(next, keyed: false) }

    private func walk(_ next: String, keyed: Bool) {
        if NSEvent.modifierFlags.contains(.command) { return session.openToTheRight(session.notePage(at: next)) }
        guard next != path else { return openNote(path) }
        session.graphWalk.prepare(next, options: options, style: style, in: store.vault, keyed: keyed) { [session, pane, path] in
            session.go(.localGraph(next), in: pane, from: .localGraph(path))
        }
    }

    /// The notes are read here and now; similar ones show when they are ready.
    private func turnMeaningOn() {
        SemanticPrefs.enabled = true
        Task {
            await MacSemantic.update(store).value
            await model.load(request, vault: store.vault)
        }
    }

    /// Beside the graph when a pane is there, so the graph stays.
    private func openNote(_ path: String) {
        let route = session.notePage(at: path)
        if let pane, let beside = session.tabs[session.active].tree.neighbour(of: pane, toward: .left) {
            session.go(route, in: beside)
        } else {
            session.open(route)
        }
    }
}

// MARK: - Header

/// Where the page is, a way to another note, and what the map shows.
private struct NearGraphHeader: View {
    let path: String
    let model: NearGraphModel
    let walk: (String) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @Environment(\.paneID) private var pane
    @State private var isFinding = false

    var body: some View {
        HStack(spacing: MacTokens.space2) {
            GraphCrumb { session.go(.graph, in: pane) }
            // A split pane's bar has the name already.
            if !visibility.split {
                KoreIcon(name: "ChevronRight", size: 12).foregroundStyle(MacTokens.textMuted)
                Text(model.near?.center.note.displayTitle ?? NoteNaming.stem(path))
                    .font(MacTokens.headline).foregroundStyle(MacTokens.text)
                    .lineLimit(1).truncationMode(.middle)
                    .accessibilityAddTraits(.isHeader)
            }
            if let near = model.near {
                Text(count(near)).font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary).monospacedDigit().lineLimit(1).layoutPriority(-1)
            }
            Spacer(minLength: MacTokens.space2)
            GoToNoteButton { isFinding = true }
                .popover(isPresented: $isFinding, arrowEdge: .bottom) {
                    ChoicePicker(prompt: "Go to a note", empty: "No note with that name.",
                                 rows: { query in PickerChoice.notes(query, limit: RelationPicker.shown, in: store, without: [path]) { walk($0.path) } },
                                 close: { isFinding = false })
                }
            GraphOptionsButton(isNear: true)
        }
        .padding(.leading, NotesTable.inset)
        .padding(.trailing, visibility.split ? MacTokens.space4 : PaneCorner.room)
        .frame(height: visibility.split ? MacTokens.titleBar : MacTokens.pageBar)
    }

    private func count(_ near: Nearby) -> String {
        let count = ContextSources.count(near.count)
        guard let steps = model.steps else { return count }
        return count + ", \(steps.shown.formatted()) more at two steps" + (steps.left > 0 ? ", \(steps.left.formatted()) not shown" : "")
    }
}

/// The way back to the map of everything.
private struct GraphCrumb: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            Text("Whole vault").font(MacTokens.row)
                .foregroundStyle(isHovering ? MacTokens.text : MacTokens.textSecondary)
                .fixedSize()
                .contentShape(Rectangle())
        }
        .buttonStyle(.korePlain)
        .onPointer { isHovering = $0 }
        .accessibilityIdentifier("graph.whole")
    }
}

/// Looks like the field the vault's map has in the same place.
private struct GoToNoteButton: View {
    let action: () -> Void
    @State private var isHovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: MacTokens.space1) {
                KoreIcon(name: "Search", size: 14)
                Text("Go to a note").font(MacTokens.control)
                Spacer(minLength: 0)
            }
            .foregroundStyle(MacTokens.textMuted)
            .padding(.horizontal, MacTokens.space3)
            .frame(minWidth: 120, idealWidth: 176, maxWidth: 176)
            .frame(height: MacTokens.rowSingle)
            .background(Capsule().fill(isHovering ? MacTokens.surfaceActive : MacTokens.surfaceHover).toneFade(isHovering))
            .contentShape(Capsule())
        }
        .buttonStyle(.korePlain)
        .onPointer { isHovering = $0 }
        .accessibilityIdentifier("graph.goto")
    }
}

/// What a map of the Graph shows, behind one button on both.
struct GraphOptionsButton: View {
    /// The map around a note has steps and tags too.
    let isNear: Bool
    @AppStorage("kore.mac.localGraph.depth") private var depth = 1
    @AppStorage("kore.mac.localGraph.tags") private var tags = false
    @AppStorage("kore.mac.graphDaily") private var daily = false
    @State private var isOpen = false

    var body: some View {
        StripButton(icon: "Sliders", help: "View options") { isOpen.toggle() }
            .popover(isPresented: $isOpen, arrowEdge: .bottom) {
                VStack(alignment: .leading, spacing: MacTokens.space3) {
                    if isNear {
                        row("Two steps", Binding { depth > 1 } set: { depth = $0 ? 2 : 1 })
                        row("Tags", $tags)
                    }
                    row("Daily notes", $daily)
                }
                .popoverCard(width: 200)
            }
            .accessibilityIdentifier("graph.options")
    }

    private func row(_ title: String, _ isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            Text(title).font(MacTokens.control).foregroundStyle(MacTokens.text).frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.kore)
        .controlSize(.mini)
    }
}

// MARK: - Map

/// The map with the pointer and the keys: arrows go from note to note,
/// Return walks to it, ⌘Return opens to the right, Delete goes back.
private struct NearMapPane: View {
    let model: NearGraphModel
    let near: Nearby
    let tag: String?
    let style: NearMap.Style
    let colors: GraphColors
    let pane: MacPane.ID?
    let walk: (String, Bool) -> Void
    let open: () -> Void
    let reveal: (NearRowID) -> Void
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility
    @State private var map: NearMap?
    @State private var size: CGSize = .zero
    @State private var arrival: NearMapView.Arrival?
    @FocusState private var hasKeys: Bool

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if let map {
                NearMapView(map: map, look: .mac, color: ink, lit: model.lit, litRelation: model.litGroup, arrival: arrival, pick: pick)
                    .onPointerMove { at in model.light(at.flatMap(map.note(at:))) }
                if near.isAlone { empty }
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { hasKeys = true }
        .focusable()
        .focused($hasKeys)
        .focusEffectDisabled()
        .overlay {
            // The dot the keys are on says so itself.
            if hasKeys, model.lit.isEmpty {
                RoundedRectangle(cornerRadius: MacTokens.radius, style: .continuous).strokeBorder(MacTokens.accent, lineWidth: 2)
                    .padding(MacTokens.space1)
                    .allowsHitTesting(false)
            }
        }
        .onKeyPress(keys: [.upArrow, .leftArrow, .downArrow, .rightArrow, .return, .delete], action: press)
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0; lay() }
        .onChange(of: Drawn(groups: near.groups, further: near.further, tag: tag, suggestions: model.suggestions, style: style)) { lay() }
        .onChange(of: visibility.front, initial: true) { _, isFront in if isFront { arrive() } }
        .clipped()
    }

    /// What a new map is laid out for.
    private struct Drawn: Equatable {
        let groups: [RelationGroup]
        let further: [String: [LinkedNote]]
        let tag: String?
        let suggestions: [RelationSuggestion]
        let style: NearMap.Style
    }

    private var empty: some View {
        VStack(spacing: 2) {
            Text("No links yet").font(MacTokens.font(MacTokens.textXs, .semibold)).foregroundStyle(MacTokens.text)
            Text(map?.dots.contains { $0.kind == .suggested } == true ? "The hollow dot is a similar note, not linked yet." : "Add the first relation from the list.")
                .font(MacTokens.meta).foregroundStyle(MacTokens.textSecondary)
        }
        .padding(.bottom, MacTokens.space6)
    }

    private func ink(_ id: String) -> Color { colors.ink(id.hasPrefix("#") ? String(id.dropFirst()) : store.noteTags[id]?.first) }

    private func lay() {
        guard size.width > 0, size.height > 0 else { return }
        let next = NearMap(center: near.center, groups: near.groups, tag: tag, suggestions: model.suggestions, further: near.further, style: style, size: size)
        map = next
        model.steps = near.further.isEmpty ? nil : (next.further, next.furtherLeftOut)
        stand()
    }

    /// The page is in front: its dots come from where the last page had them.
    private func arrive() {
        arrival = .init(places: session.graphWalk.dots(in: pane))
        if session.graphWalk.takeKeys() { hasKeys = true }
        stand()
    }

    private func stand() {
        guard visibility.front, let map else { return }
        session.graphWalk.stand(Dictionary(map.dots.map { ($0.id, $0.at) }, uniquingKeysWith: { first, _ in first }), in: pane)
    }

    private func pick(_ dot: NearMap.Dot) { pick(dot, keyed: false) }

    private func pick(_ dot: NearMap.Dot, keyed: Bool) {
        guard let map else { return }
        switch model.destination(of: dot, on: map) {
        case .center: open()
        case .note(let path): walk(path, keyed)
        case .tag(let tag): session.open(.tag(tag))
        case .rows(let rows): model.show(rows, scroll: reveal)
        }
    }

    private func press(_ key: KeyPress) -> KeyPress.Result {
        guard let map else { return .ignored }
        let stops = map.dots.filter { $0.kind != .center && $0.kind != .further }
        let current = stops.firstIndex { model.lit == [$0.id] }
        switch key.key {
        case .delete:
            guard session.canGoBack else { return .ignored }
            session.goBack()
        case .return:
            // A step taken with ⌘ opens to the right by itself.
            if let current {
                pick(stops[current], keyed: true)
            } else if key.modifiers.contains(.command) {
                session.openToTheRight(session.notePage(at: near.center.id))
            } else {
                open()
            }
        default:
            guard !stops.isEmpty else { return .ignored }
            let step = key.key == .downArrow || key.key == .rightArrow ? 1 : -1
            model.light(stops[((current ?? (step > 0 ? -1 : stops.count)) + step + stops.count) % stops.count].id)
        }
        return .handled
    }
}

private extension NearMapView.Look {
    @MainActor static var mac: Self {
        Self(surface: MacTokens.surface, text: MacTokens.text, quiet: MacTokens.textSecondary, line: MacTokens.textMuted, faintLine: MacTokens.border,
             chip: MacTokens.surfaceHover, name: MacTokens.font(MacTokens.text2xs), center: MacTokens.font(MacTokens.textXs, .semibold),
             relation: MacTokens.font(MacTokens.text2xs), target: 28)
    }
}
