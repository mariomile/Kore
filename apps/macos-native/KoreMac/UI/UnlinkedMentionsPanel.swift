import SwiftUI

/// The notes whose prose names this one without linking to it (Tauri's
/// unlinked-mentions-panel.tsx), under the backlinks and drawn as they are.
/// Link turns the words into a `[[wiki link]]`, and the row goes up among
/// the backlinks.
struct UnlinkedMentionsPanel: View {
    /// The note they name.
    let page: String
    let links: NoteLinks
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store

    var body: some View {
        let mentions = links.mentions, folded = session.foldedSources[page] ?? []
        FootSection(title: mentions.count == 1 ? "Unlinked mention" : "Unlinked mentions", count: mentions.count,
                    isOpen: session.unlinkedOpen, id: "unlinked.header") {
            session.unlinkedOpen.toggle()
        } rows: {
            BatchedRows(items: mentions, lines: { folded.contains($0.id) ? 0 : 1 }) { mention in
                FootRow(item: FootItem(note: mention.note, look: store.look(of: mention.note), quotes: [mention.quote]),
                        isOpen: !folded.contains(mention.id), mark: .mention, link: link(mention), id: "unlinked.row") {
                    session.fold([mention.id], on: page, !folded.contains(mention.id))
                } open: { quote in
                    session.show(mention.note.path, at: quote?.offset)
                }
                .transition(.foldReveal)
            }
        }
    }

    private func link(_ mention: UnlinkedMention) -> FootLink {
        FootLink(phase: links.phases[mention.id] ?? .ready) { Task { await links.link(mention, in: store) } }
    }
}
