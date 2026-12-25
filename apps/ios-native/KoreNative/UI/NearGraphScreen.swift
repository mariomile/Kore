import SwiftUI

/// The Graph around one note, on the iPhone: a small map of the notes near it
/// and, under it, the same notes by relation, where relations are named,
/// added and removed. A tap walks to a note on this same page, so the arrow
/// goes back a note at a time; a tap on the middle opens the note itself.
struct NearGraphScreen: View {
    /// The note the page was opened from.
    let start: String
    @Environment(VaultStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openNote) private var openNote
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("kore.graph.twoSteps") private var twoSteps = false
    @AppStorage("kore.graph.tags") private var tags = false
    @AppStorage("kore.graph.daily") private var daily = false
    @AppStorage(SemanticPrefs.key) private var semantic = true
    @State private var center: String
    /// The notes walked from, the last one at the end.
    @State private var trail: [String] = []
    @State private var model = NearGraphModel()
    @State private var colors = GraphColors()
    @State private var walking: Task<Void, Never>?
    @State private var asked: RelationAsk?
    @State private var isChoosing = false
    @State private var notice: PropertyNotice?
    @State private var height: CGFloat = 0
    /// The map leaves the list more than half of a short screen.
    private static let mapHeight: CGFloat = 276, mapShare: CGFloat = 0.42

    init(path: String) {
        start = path
        _center = State(initialValue: path)
    }

    var body: some View {
        content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .navigationTitle("Graph")
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarBackButtonHidden(true)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(action: back) { Label("Back", image: "ChevronLeft") }
                        .accessibilityIdentifier("graph.back")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { isChoosing = true } label: { Label("View options", image: "Sliders") }
                        .accessibilityIdentifier("graph.options")
                }
            }
            .task(id: request) {
                await model.load(request, vault: store.vault, style: .phone)
                colors = GraphColors(noteTags: store.noteTags)
            }
            .sheet(isPresented: $isChoosing) { NearGraphOptions(twoSteps: $twoSteps, tags: $tags, daily: $daily) }
            .sheet(item: $asked) { ask in
                if let near = model.near {
                    RelationSheet(ask: ask, near: near, editor: editor) { change in write(change) }
                        .environment(store)
                }
            }
            .modifier(NoticeToast(notice: $notice, covered: asked != nil || isChoosing))
            .accessibilityIdentifier("graph.page")
    }

    private var options: Nearby.Options { .init(twoSteps: twoSteps, tags: tags, daily: daily) }
    private var request: NearGraphModel.Request { .init(path: center, options: options, meaning: semantic, revision: store.revision) }
    private var tag: String? { tags ? store.noteTags[center]?.first : nil }

    @ViewBuilder private var content: some View {
        if let near = model.near {
            ScrollViewReader { scroller in
                VStack(spacing: 0) {
                    NearGraphMap(near: near, tag: tag, color: dot) { pick($0, on: $1, near, scroller) }
                        .frame(height: min(Self.mapHeight, height * Self.mapShare))
                    NearGraphRows(model: model, near: near, tag: tag, color: dot, isMeaningOn: semantic, act: act)
                        // Another note's list starts from its top.
                        .id(near.center.id)
                }
            }
        } else if model.isGone {
            EmptyState(title: "This note is no longer here", icon: "Graph", message: "It was moved or deleted.")
        }
    }

    private func dot(_ id: String) -> Color {
        let tag = id.hasPrefix("#") ? String(id.dropFirst()) : store.noteTags[id]?.first
        return Color(token: colors.option(tag).map(Tokens.optionDot) ?? Tokens.textMuted)
    }

    // MARK: Going

    private func pick(_ dot: NearMap.Dot, on map: NearMap, _ near: Nearby, _ scroller: ScrollViewProxy) {
        switch dot.kind {
        case .center: open(dot.id)
        case .tag: show(tag: String(dot.id.dropFirst()))
        case .more:
            if let group = near.groups.first(where: { $0.members.contains { map.dot($0.id) == nil } }) { reveal(group.id, scroller) }
        case .related, .linked, .suggested, .further:
            // A note not made yet has no page: its row says what can be done.
            if near.member(dot.id).map({ $0.linked == nil }) == true { reveal(dot.group ?? .link, scroller) } else { walk(to: dot.id) }
        }
    }

    private func reveal(_ group: RelationGroup.Kind, _ scroller: ScrollViewProxy) {
        model.opened.insert(group)
        withAnimation(Animation.koreSmooth.reduced(reduceMotion)) { scroller.scrollTo(group, anchor: .top) }
    }

    private func walk(to next: String) {
        guard next != center else { return }
        Haptics.selection()
        go(to: next, leaving: trail + [center])
    }

    private func back() {
        guard let last = trail.last else { return dismiss() }
        go(to: last, leaving: Array(trail.dropLast()))
    }

    /// Reads the next note first, so the dots glide and the list is whole.
    private func go(to next: String, leaving behind: [String]) {
        walking?.cancel()
        let vault = store.vault, options = options
        walking = Task {
            let near = await cancellableDetached { Nearby(of: next, in: vault, options: options, style: .phone) }
            guard !Task.isCancelled else { return }
            let model = NearGraphModel()
            if let near { model.start(with: near) }
            self.model = model
            center = next
            trail = behind
        }
    }

    private func open(_ path: String) {
        // The page under this one is that note.
        guard path != start else { return dismiss() }
        store.openSource(store.summary(at: path), at: nil) { openNote($0) }
    }

    private func show(tag: String) { NotificationCenter.default.post(name: .koreOpenTag, object: tag) }

    // MARK: What the list asks

    private func act(_ action: NearGraphAction) {
        switch action {
        case .walk(let path): walk(to: path)
        case .open(let path): open(path)
        case .create(let title): if let note = store.createLinkedNote(title) { openNote(note) } else { Haptics.notify(.warning) }
        case .tag(let tag): show(tag: tag)
        case .showDays: daily = true
        case .turnMeaningOn: turnMeaningOn()
        case .ask(let ask): asked = ask
        case .remove(let relation, let end): write { try editor.remove(relation, from: end) }
        case .dismiss(let suggestion): write { try model.dismiss(suggestion, vault: store.vault) }
        case .accept(let suggestion):
            if let relation = suggestion.relation {
                write { try editor.add(relation, to: .note(suggestion.note)) }
            } else {
                asked = RelationAsk(end: .note(suggestion.note))
            }
        }
    }

    private var editor: RelationEditor {
        RelationEditor(vault: store.vault, center: center, title: { [store] in store.summary(at: $0).displayTitle }) { [store] path, change in
            do {
                _ = try store.vault.edit(path, change)
            } catch CocoaError.fileReadNoSuchFile {
                throw RelationEdit.Refusal.gone
            }
            store.noteChangedOnDisk(path)
            // The note's own page may be open under this one.
            NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: path)
        }
    }

    private func write(_ change: () throws -> RelationEditor.Done) {
        do {
            let done = try change()
            Haptics.notify(.success)
            notice = PropertyNotice(text: done.notice, icon: "Check") {
                do { try done.undo() } catch { fail(error) }
            }
        } catch {
            fail(error)
        }
    }

    private func fail(_ error: any Error) {
        Haptics.notify(.error)
        notice = PropertyNotice(text: error.localizedDescription, icon: "Info")
    }

    private func turnMeaningOn() {
        SemanticPrefs.enabled = true
        Task {
            await store.readForMeaning()
            await model.load(request, vault: store.vault, style: .phone)
        }
    }
}

/// The map, as wide as the screen; its dots glide when the note in the middle changes.
private struct NearGraphMap: View {
    let near: Nearby
    let tag: String?
    let color: (String) -> Color
    let pick: (NearMap.Dot, NearMap) -> Void
    @State private var size: CGSize = .zero

    var body: some View {
        ZStack(alignment: .bottom) {
            Color.clear
            if size.width > 0, size.height > 0 {
                let map = NearMap(center: near.center, groups: near.groups, tag: tag, further: near.further, style: .phone, size: size)
                NearMapView(map: map, look: .phone, color: color) { pick($0, map) }
            }
            if near.isAlone {
                VStack(spacing: Tokens.space1) {
                    Text("No links yet").font(.kore(.control, .semibold)).foregroundStyle(Color(token: Tokens.text))
                    Text("Add the first relation from the list.").font(.kore(.secondary)).foregroundStyle(Color(token: Tokens.textSecondary))
                }
                .padding(.bottom, Tokens.space2)
            }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
        .clipped()
    }
}

/// What the map and the list show.
private struct NearGraphOptions: View {
    @Binding var twoSteps: Bool
    @Binding var tags: Bool
    @Binding var daily: Bool

    var body: some View {
        KoreSheet(title: "View options") {
            KoreCard {
                KoreToggleRow(title: "Two steps", isOn: $twoSteps)
                KoreToggleRow(title: "Tags", isOn: $tags)
                KoreToggleRow(title: "Daily notes", isOn: $daily)
            }
        }
    }
}

private extension NearMapView.Look {
    @MainActor static var phone: Self {
        Self(surface: Color(token: Tokens.surfaceApp), text: Color(token: Tokens.text), quiet: Color(token: Tokens.textSecondary),
             line: Color(token: Tokens.textMuted), faintLine: Color(token: Tokens.border), chip: Color(token: Tokens.surfaceHover),
             name: .kore(.meta), center: .kore(.meta, .semibold), relation: .kore(.meta), target: KoreLayout.target, nameWidth: 100)
    }
}
