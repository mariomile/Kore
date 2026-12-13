import SwiftUI

/// An Obsidian base (`.base`) as a database page (Tauri's base route): the
/// collection page over the base engine (BasePage, shared with the iPhone).
/// Views, filters, sorts, grouping and shown columns are written back into
/// the `.base` file; cells edit the notes' frontmatter; formulas are read-only.
struct BaseDatabasePage: View {
    let path: String
    /// The view a `[[X.base#View]]` link named.
    let view: String?
    @Environment(VaultStore.self) private var store
    @State private var page: BasePage?

    var body: some View {
        Group {
            if let page, let type = page.type, page.state != nil {
                CollectionPage(type: type, base: page)
            } else if page?.failed == true {
                EmptyState(icon: "Sym-database", title: "Couldn’t open this base", detail: path)
            } else {
                Color.clear
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: path) {
            let page = BasePage(path: path, store: store)
            self.page = page
            await page.load(view: view)
        }
        .onChange(of: store.revision) { Task { await page?.load(view: nil) } }
        .onChange(of: page?.state?.current.id) { page?.run() }
    }
}
