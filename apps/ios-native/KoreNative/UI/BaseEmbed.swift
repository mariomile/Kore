import SwiftUI
import UIKit

/// `![[Projects.base#View]]` in a note (Tauri's embedded base): a card with
/// the base's name and view, a button that opens the database page, and the
/// view's first rows. The card reads the base; changes happen on the page.
final class BaseEmbedCard: UIView, LiveCard {
    private let host: UIHostingController<AnyView>

    init(target: String, view: String?, store: VaultStore, open: @escaping (NoteSummary) -> Void,
         openBase: @escaping () -> Void, height: @escaping (CGFloat) -> Void) {
        host = UIHostingController(rootView: AnyView(EmptyView()))
        super.init(frame: .zero)
        host.rootView = AnyView(BaseEmbedView(target: target, view: view, open: open, openBase: openBase, height: height).environment(store))
        host.view.backgroundColor = .clear
        host.view.frame = bounds
        host.view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        if #available(iOS 16.4, *) { host.safeAreaRegions = [] }
        addSubview(host.view)
        accessibilityIdentifier = "base-embed"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError() }

    func stop() {}
}

struct BaseEmbedView: View {
    let target: String
    let view: String?
    let open: (NoteSummary) -> Void
    let openBase: () -> Void
    let height: (CGFloat) -> Void
    @Environment(VaultStore.self) private var store
    @State private var loaded: Loaded?
    @State private var failed = false

    /// Rows the card shows before "N more".
    static let preview = 8

    struct Loaded {
        let database: BaseDatabase
        let values: [String: [String: FrontmatterValue]]
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Tokens.space2) {
            header
            if let loaded {
                rows(loaded)
            } else {
                message(failed ? "Couldn’t open this base." : "Loading view\u{2026}")
            }
        }
        .padding(Tokens.space3)
        .fixedSize(horizontal: false, vertical: true)
        .background(GeometryReader { proxy in
            Color.clear.onAppear { height(proxy.size.height) }
                .onChange(of: proxy.size.height) { _, value in height(value) }
        })
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .task(id: "\(target)#\(view ?? "")#\(store.revision)") { await load() }
    }

    private var header: some View {
        HStack(spacing: Tokens.space2) {
            KoreIcon(name: "TableView", size: 18).foregroundStyle(Color(token: Tokens.textSecondary)).frame(width: 22)
            Text(title).font(.inter(16, .semibold)).foregroundStyle(Color(token: Tokens.text)).lineLimit(1)
            if let loaded {
                Text("\(loaded.database.view.rows.count)").font(.inter(14)).monospacedDigit().foregroundStyle(Color(token: Tokens.textMuted))
            }
            Spacer(minLength: 0)
            Button {
                Haptics.selection()
                openBase()
            } label: {
                KoreIcon(name: "ExternalLink", size: 18)
                    .foregroundStyle(Color(token: Tokens.textMuted))
                    .frame(width: 36, height: 36)
                    .background(Circle().fill(Color(token: Tokens.surfaceActive)))
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
            }
            .buttonStyle(PressScaleStyle())
            .accessibilityLabel("Open base")
        }
    }

    /// "Projects · By status": the base, then the view shown.
    private var title: String {
        let name = BaseFile.displayName(target)
        guard let view = loaded?.database.view.name else { return name }
        return name + " \u{00B7} " + view
    }

    @ViewBuilder private func rows(_ loaded: Loaded) -> some View {
        let database = loaded.database
        // The first rows only, and a count of the rest that are notes: no
        // pair is built for a row the embed never shows.
        let total = database.view.rows.reduce(0) { store.note(at: $1.path) == nil ? $0 : $0 + 1 }
        let shown = Array(database.view.rows.lazy.compactMap { row in store.note(at: row.path).map { (note: $0, computed: row.computed) } }.prefix(Self.preview))
        let columns = Array((database.view.columns.isEmpty ? database.fields.map(\.key) : database.view.columns).prefix(2))
        if total == 0 {
            message("No notes in this view.")
        } else {
            VStack(spacing: 0) {
                ForEach(shown, id: \.note.path) { item in
                    Button { open(item.note) } label: {
                        HStack(spacing: Tokens.space3) {
                            Text(item.note.displayTitle)
                                .font(.inter(15, .medium))
                                .foregroundStyle(Color(token: Tokens.text))
                                .lineLimit(1)
                            Spacer(minLength: 0)
                            Text(detail(item.note.path, item.computed, columns: columns, values: loaded.values))
                                .font(.inter(13))
                                .foregroundStyle(Color(token: Tokens.textMuted))
                                .lineLimit(1)
                        }
                        .frame(minHeight: 44)
                        .padding(.horizontal, Tokens.space2)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                if total > Self.preview {
                    Button(action: openBase) {
                        Text("\(total - Self.preview) more")
                            .font(.inter(14, .medium))
                            .foregroundStyle(Color(token: Tokens.accent))
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .padding(.horizontal, Tokens.space2)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .background(RoundedRectangle(cornerRadius: Tokens.radiusLg, style: .continuous).fill(Color(token: Tokens.surface)))
        }
    }

    /// The first columns' values, `[[links]]` read as their names.
    private func detail(_ path: String, _ computed: [String: FrontmatterValue], columns: [String], values: [String: [String: FrontmatterValue]]) -> String {
        columns.compactMap { key -> String? in
            guard let value = computed[key] ?? values[path]?[key] else { return nil }
            let text = value.items.map(NoteField.linkLabel).joined(separator: ", ")
            return text.isEmpty ? nil : text
        }
        .joined(separator: " \u{00B7} ")
    }

    private func message(_ text: String) -> some View {
        Text(text)
            .font(.inter(14))
            .foregroundStyle(Color(token: Tokens.textMuted))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, Tokens.space2)
    }

    private func load() async {
        guard let path = store.filePath(target) else { failed = true; return }
        let vault = store.vault, summaries = store.notes, wanted = view
        let result: Loaded? = await Task.detached(priority: .userInitiated) {
            guard let text = try? vault.read(path), let definition = try? BaseFile.parse(text) else { return nil }
            let notes = BasePage.inputs(vault: vault, notes: summaries)
            let index = wanted.flatMap { name in definition.views.firstIndex { $0.name == name } } ?? 0
            let database = baseDatabase(definition, view: index, notes: notes, now: Date(), thisPath: path)
            return Loaded(database: database, values: Dictionary(notes.map { ($0.path, $0.frontmatter) }, uniquingKeysWith: { a, _ in a }))
        }.value
        // The vault changed meanwhile: a newer read is on its way.
        guard !Task.isCancelled else { return }
        loaded = result
        failed = result == nil
    }
}
