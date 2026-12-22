import Foundation

/// The top of a base's first view, small enough for a card.
struct BaseCard: Sendable {
    let columns: [String]
    let rows: [[String]]

    static let maxColumns = 3, maxRows = 4
}

/// Runs bases for their cards. One vault read serves every base on a page,
/// and stays until the notes change.
actor BaseCards {
    static let shared = BaseCards()
    private var read: (root: URL, revision: Int, vault: BaseVault)?

    func card(at url: URL, in vault: Vault, notes: [NoteSummary], revision: Int) -> BaseCard? {
        guard !Task.isCancelled, let text = try? String(contentsOf: url, encoding: .utf8),
              let definition = try? BaseFile.parse(text), !definition.views.isEmpty else { return nil }
        if read?.root != vault.root || read?.revision != revision {
            read = (vault.root, revision, BaseVault(notes: BasePage.inputs(vault: vault, notes: notes)))
        }
        guard let read else { return nil }
        let result = BaseRun.run(definition, view: 0, vault: read.vault, now: Date().timeIntervalSince1970 * 1000)
        return BaseCard(columns: result.columns.prefix(BaseCard.maxColumns).map(\.label),
                        rows: result.rows.prefix(BaseCard.maxRows).map { $0.cells.prefix(BaseCard.maxColumns).map(\.text) })
    }
}
