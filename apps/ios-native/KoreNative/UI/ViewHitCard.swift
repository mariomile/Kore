import SwiftUI

/// The saved views the words name, over the notes: each opens its type's
/// page on it.
struct ViewHitCard: View {
    let hits: [ViewHit]
    let open: (ViewHit) -> Void
    @Environment(VaultStore.self) private var store
    @State private var counts: [String: Int] = [:]

    var body: some View {
        if !hits.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                SectionLabel(text: "Views")
                    .padding(.horizontal, Tokens.sectionInset)
                    .padding(.bottom, Tokens.space1)
                Card {
                    ForEach(hits) { hit in
                        Button { open(hit) } label: {
                            KoreRow(glyph: hit.view.noteLayout.icon, title: hit.view.name, subtitle: subtitle(hit), accessory: .chevron)
                                .padding(.horizontal, Tokens.rowPadding)
                        }
                        .buttonStyle(KorePressStyle())
                        .accessibilityIdentifier("search-view")
                    }
                }
            }
            .task(id: hits.map(\.id)) {
                for hit in hits where counts[hit.id] == nil {
                    counts[hit.id] = await store.rows(of: hit.type, in: hit.view).count
                }
            }
        }
    }

    private func subtitle(_ hit: ViewHit) -> String {
        guard let count = counts[hit.id] else { return hit.type.name }
        return "\(hit.type.name) \u{00B7} \(noteCountLabel(count))"
    }
}
