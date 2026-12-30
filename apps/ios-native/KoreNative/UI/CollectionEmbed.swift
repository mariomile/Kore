import SwiftUI
import UIKit

/// A ` ```collection ` fence drawn as a live view of a type's notes, laid
/// over the room the fence's paragraph keeps (as `WebCard`): a header with
/// the view, its count, View options and a way to remove it, then a preview
/// of the rows (apps/desktop/src/editor/collection-embed).
final class CollectionCard: UIView, LiveCard {
    private let host: UIHostingController<AnyView>
    private let store: VaultStore
    /// Where its fence stands in the text, kept by the editor as it lays out.
    var location = 0

    init(fence: CollectionFence, store: VaultStore, open: @escaping (NoteSummary) -> Void,
         change: @escaping (CollectionFence, CollectionFence?, _ near: Int) -> (() -> Void)?, height: @escaping (CGFloat) -> Void) {
        self.store = store
        host = UIHostingController(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        let root = CollectionEmbedView(written: fence, open: open, change: { [weak self] old, new in self.flatMap { change(old, new, $0.location) } },
                                       present: { [weak self] in self?.present($0) }, height: height)
            .environment(store)
        host.rootView = AnyView(root)
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        addSubview(host.view)
        accessibilityIdentifier = "collection-embed"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stop() {}

    /// A card with nothing in it, while the editor has no vault yet.
    static var empty: any LiveCard { EmptyCard() }

    /// A sheet over the note (the card's own view has no controller), once
    /// one on its way out has left.
    private func present(_ content: AnyView) {
        guard var top = window?.rootViewController else { return }
        while let next = top.presentedViewController {
            guard !next.isBeingDismissed else {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) { [weak self] in self?.present(content) }
                return
            }
            top = next
        }
        let sheet = UIHostingController(rootView: AnyView(content.environment(store).tint(Color(token: Tokens.accent))))
        if let presentation = sheet.sheetPresentationController {
            presentation.detents = [.medium(), .large()]
            presentation.prefersGrabberVisible = true
        }
        top.present(sheet, animated: true)
    }
}

private final class EmptyCard: UIView, LiveCard {
    func stop() {}
}

/// The fence the card shows, kept current while its options sheet writes
/// several changes in a row.
private final class FenceBox {
    var fence: CollectionFence
    init(_ fence: CollectionFence) { self.fence = fence }
}

/// One of a type's views, or a reusable collection's notes. A change goes to
/// the fence's lines, or to the saved view it names, which then changes
/// wherever it shows.
struct CollectionEmbedView: View {
    /// The fence as the note has it.
    let written: CollectionFence
    let open: (NoteSummary) -> Void
    /// Writes the fence back (nil removes it from the note), and returns the
    /// way back; nil when nothing was written.
    let change: (CollectionFence, CollectionFence?) -> (() -> Void)?
    let present: (AnyView) -> Void
    let height: (CGFloat) -> Void
    @Environment(VaultStore.self) private var store
    @State private var values: [String: [String: FrontmatterValue]] = [:]
    @State private var loaded = false
    @State private var all = false

    /// Rows a preview shows before "Show all".
    static let preview = 8

    /// The settings it draws with: the fence's own, or its saved view's.
    private var lens: SavedView { store.lens(of: written) }

    /// The saved view it shows; nil for settings of its own.
    private var saved: SavedView? { if case .saved(let view) = store.view(of: written) { view } else { nil } }

    // MARK: What it shows

    var body: some View {
        let source = store.selection(of: written)
        let properties = source.properties, lens = lens
        let typed = source.notes.map { TypeRow(note: $0, values: values[$0.path] ?? [:]) }
        let rows = TypeLens.sort(TypeLens.filter(typed, lens.filters, match: lens.match, properties: properties), lens.sorts, properties: properties)
        VStack(alignment: .leading, spacing: Tokens.space2) {
            if source.isLost {
                reusableHeader(source, count: 0)
                BlockMessage("Saved view “\(source.title)” could not be found.")
            } else if source.definition != nil {
                reusableHeader(source, count: rows.count)
                pills(properties)
                content(rows, source: source, empty: lens.filters.isEmpty ? "No notes yet." : "No notes match this view.")
            } else if let type = source.types.first {
                typeBlock(type, rows: rows, source: source)
            } else {
                untyped(source.notes)
            }
        }
        .padding(Tokens.space3)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { height(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, value in height(value) }
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: source.notes.map(\.path) + [String(store.revision)]) {
            let vault = store.vault, paths = source.notes.map(\.path)
            values = await Task.detached(priority: .userInitiated) { vault.frontmatter(of: paths) }.value
            loaded = true
        }
        .task { await nameNewView() }
    }

    @ViewBuilder private func content(_ rows: [TypeRow], source: CollectionSelection, empty: String) -> some View {
        if !loaded {
            BlockMessage("Loading view\u{2026}")
        } else {
            if rows.isEmpty {
                BlockMessage(empty)
            } else {
                CollectionEmbedRows(rows: rows, properties: source.properties, lens: lens, showsAll: all, setZoom: { zoom in
                    do { try change(FenceBox(written)) { $0.zoom = zoom } } catch { Haptics.notify(.error) }
                }, open: openRow)
            }
            newRow(source)
            if source.definition != nil, !all, rows.count > Self.preview, [.table, .grid].contains(lens.noteLayout) {
                BlockAction(title: "Show all \(rows.count)") { withAnimation(.koreFade) { all = true } }
            }
        }
    }

    // MARK: A type's view

    @ViewBuilder private func typeBlock(_ type: NoteType, rows: [TypeRow], source: CollectionSelection) -> some View {
        if store.view(of: written) == .deleted {
            HStack(spacing: Tokens.space2) {
                PlaceGlyph(symbol: type.symbol ?? "Sym-widget", glyph: type.glyph).accessibilityHidden(true)
                blockTitle(type.name)
                Spacer(minLength: 0)
                trash
            }
            BlockMessage("This view was deleted")
            BlockAction(title: "Choose a view") { chooseView(of: type) }
        } else {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: Tokens.space2) {
                    PlaceGlyph(symbol: type.symbol ?? "Sym-widget", glyph: type.glyph).accessibilityHidden(true)
                    Button {
                        Haptics.selection()
                        chooseView(of: type)
                    } label: {
                        HStack(spacing: Tokens.space1) {
                            blockTitle(store.title(of: written))
                            KoreIcon(name: "ChevronDown", size: 16).foregroundStyle(Color(token: Tokens.textMuted))
                        }
                        .frame(minHeight: KoreLayout.target)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(KorePressStyle())
                    .accessibilityLabel("\(store.title(of: written)), choose another view")
                    .accessibilityIdentifier("block.view")
                    blockCount(rows.count)
                    Spacer(minLength: 0)
                    iconButton("Sliders", label: "View options", lit: lens.narrowed) { options(type.showing(source.properties)) }
                    trash
                }
                Text(written.isOnlyHere ? "\(type.name) \u{00B7} Only here" : type.name)
                    .font(.kore(.secondary))
                    .foregroundStyle(Color(token: Tokens.textSecondary))
                    .lineLimit(1)
            }
            content(rows, source: source, empty: lens.filters.isEmpty ? "No notes yet" : "No notes in this view")
            BlockAction(title: rows.count > Self.preview ? "Show all \(rows.count)" : "Open in \(type.name)") {
                IntentInbox.shared.type = TypeOpening(key: type.key, view: saved?.id)
            }
        }
    }

    private func chooseView(of type: NoteType) {
        present(AnyView(BlockViewsSheet(type: type, current: saved?.id, isAll: store.view(of: written) == .own && !written.isOnlyHere) { view in
            let had = written.isOnlyHere
            // The block's own settings go with the choice.
            guard let undo = change(written, written.showing(view)), had else { return }
            IntentInbox.shared.tell("Now it shows “\(view?.name ?? CollectionFence.allNotes)”", icon: "Check", undo: undo)
        }))
    }

    private func options(_ type: NoteType, isNew: Bool = false, isReusable: Bool = false) {
        let box = FenceBox(written), before = saved
        let state = TypeViewState.fence(type: type, lens: lens) { edit in
            try change(box, edit)
            return store.lens(of: box.fence)
        }
        var tells = !isNew
        let keep = {
            // The notice that it changes only here now is the one to stay.
            tells = false
            if before == nil { save(box.fence, in: type) } else { detach(box.fence) }
        }
        let actions = BlockViewActions(saved: before, isNew: isNew, keep: isReusable ? nil : keep) {
            if let before, tells { tellChange(from: before, in: type) }
        }
        present(AnyView(TypeViewOptionsSheet(type: type, state: state, failed: { _ in Haptics.notify(.error) }, block: actions)))
    }

    /// The block's own settings become a view of the type, which asks for its name.
    private func save(_ fence: CollectionFence, in type: NoteType) {
        do {
            let made = try store.saveView(of: fence, in: type)
            IntentInbox.shared.namingView = made.view.id
            _ = change(fence, made.fence)
        } catch { failed() }
    }

    /// From now on the block keeps the view's settings itself.
    private func detach(_ fence: CollectionFence) {
        guard let undo = change(fence, fence.detached(as: store.lens(of: fence))) else { return }
        IntentInbox.shared.tell("Now it changes only here", icon: "Check", undo: undo)
    }

    /// The options have closed on a saved view that changed: it did so
    /// wherever it shows, and there is a way back.
    private func tellChange(from before: SavedView, in type: NoteType) {
        guard var now = store.type(type.key)?.views.first(where: { $0.id == before.id }) else { return }
        now.name = before.name
        guard now != before else { return }
        IntentInbox.shared.tell("Changed “\(before.name)” wherever it shows", icon: "Check") { [store] in
            do { try store.restoreSettings(of: before, in: type) } catch { failed() }
        }
    }

    /// A view this block was just made for opens its options on its name.
    private func nameNewView() async {
        guard let saved, IntentInbox.shared.namingView == saved.id, let type = store.type(of: written) else { return }
        IntentInbox.shared.namingView = nil
        // The keyboard and the slash menu are still leaving.
        try? await Task.sleep(for: .milliseconds(250))
        options(type, isNew: true)
    }

    private func failed() { IntentInbox.shared.tell("Couldn’t save the view") }

    // MARK: A removed type

    /// The notes that keep the tag of a type that is gone, by title. Until the
    /// vault's types are read, only its tag.
    @ViewBuilder private func untyped(_ notes: [NoteSummary]) -> some View {
        let tag = if case .tag(let tag) = written.selection { tag } else { "" }
        HStack(spacing: Tokens.space2) {
            PlaceGlyph(symbol: "Hash").accessibilityHidden(true)
            blockTitle(tag)
            blockCount(notes.count)
            Spacer(minLength: 0)
            trash
        }
        if store.knowsTypes {
            BlockMessage("No longer a type")
            VStack(spacing: 0) {
                ForEach(notes.prefix(Self.preview)) { note in
                    Button { openRow(note) } label: {
                        Text(note.displayTitle)
                            .font(.kore(.control, .medium))
                            .foregroundStyle(Color(token: Tokens.text))
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, minHeight: KoreLayout.rowSingle, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(KorePressStyle())
                }
            }
            if !notes.isEmpty { BlockAction(title: notes.count > Self.preview ? "Show all \(notes.count)" : "Open #\(tag)") { IntentInbox.shared.tag = tag } }
        }
    }

    // MARK: A reusable collection

    private func reusableHeader(_ source: CollectionSelection, count: Int) -> some View {
        // The options list every field its notes have.
        let type = source.types.first?.showing(source.properties)
        return HStack(spacing: Tokens.space2) {
            PlaceGlyph(symbol: "Sym-widget").accessibilityHidden(true)
            blockTitle(source.title)
            blockCount(count)
            Spacer(minLength: 0)
            if let type { iconButton("Sliders", label: "View options", lit: lens.narrowed) { options(type, isReusable: true) } }
            trash
        }
    }

    /// Tauri's shape switcher: icons in one soft track, the chosen shape
    /// lit with its name, and only the shapes its fields can draw.
    private func pills(_ properties: [SchemaProperty]) -> some View {
        KoreSegmented(
            options: CollectionFence.layouts.filter { $0.fits(properties) }.map { .init(value: $0, icon: $0.icon, label: $0.label) },
            selection: Binding(get: { lens.noteLayout }, set: { layout in
                guard lens.noteLayout != layout else { return }
                Haptics.selection()
                do { try change(FenceBox(written)) { $0.view = layout } } catch { Haptics.notify(.error) }
            }))
    }

    // MARK: Parts

    private func blockTitle(_ words: String) -> some View {
        Text(words).font(.kore(.headline)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
    }

    private func blockCount(_ count: Int) -> some View {
        Text("\(count)").font(.kore(.control)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
            .accessibilityIdentifier("block.count")
    }

    private var trash: some View {
        iconButton("Trash", label: "Remove from note", lit: false) {
            guard let undo = change(written, nil) else { return }
            IntentInbox.shared.tell("Removed from note", icon: "Check", undo: undo)
        }
    }

    private func iconButton(_ icon: String, label: String, lit: Bool, action: @escaping () -> Void) -> some View {
        KoreIconButton(icon: icon, label: label, kind: .content, tint: lit ? Tokens.accent : Tokens.textSecondary) {
            Haptics.selection()
            action()
        }
    }

    private func openRow(_ note: NoteSummary) {
        Haptics.selection()
        open(note)
    }

    /// "New" under the rows: a note this block takes, with what its view asks
    /// for, opened to write.
    private func newRow(_ source: CollectionSelection) -> some View {
        Button {
            if let made = store.newNote(in: source, fitting: lens) { openRow(made) } else { Haptics.notify(.error) }
        } label: {
            HStack(spacing: Tokens.space2) {
                KoreIcon(name: "Plus", size: 16)
                Text("New").font(.kore(.control))
            }
            .foregroundStyle(Color(token: Tokens.textMuted))
            .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
        .accessibilityLabel("New")
    }

    /// Changes the settings where the block keeps them: its lines in the
    /// note, or the saved view it shows.
    private func change(_ box: FenceBox, _ edit: (inout SavedView) throws -> Void) throws {
        guard let own = try store.change(box.fence, edit), own != box.fence else { return }
        _ = change(box.fence, own)
        box.fence = own
    }
}

/// A line under a block's notes that leads on, in the accent.
private struct BlockAction: View {
    let title: String
    let action: () -> Void

    var body: some View {
        Button {
            Haptics.selection()
            action()
        } label: {
            Text(title)
                .font(.kore(.control, .medium))
                .foregroundStyle(Color(token: Tokens.accent))
                .frame(maxWidth: .infinity, minHeight: KoreLayout.target, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(KorePressStyle())
    }
}
