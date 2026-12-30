import SwiftUI

/// The notes that link to this one, and those that only name it. A box the
/// page never reads: a new list redraws the foot alone.
@MainActor @Observable final class NoteLinks {
    private(set) var incoming: [Backlink] = []
    private(set) var mentions: [UnlinkedMention] = []
    /// The mentions being linked, or that could not be, by source.
    private(set) var phases: [String: FootLink.Phase] = [:]
    /// The sources that have just come up from the mentions.
    private(set) var fresh: Set<String> = []

    func load(_ note: NoteSummary, from store: VaultStore, session: MacSession) async {
        // Not called once a newer revision or another note took over.
        await store.backlinks(to: note) { found in
            // Only a mention being linked needs a pass over the incoming sources.
            var arrived = Set(phases.compactMap { id, phase in phase == .linking ? id : nil })
            if !arrived.isEmpty { arrived.formIntersection(found.lazy.map(\.id)) }
            if arrived.isEmpty {
                incoming = found
            } else {
                welcome(arrived, among: found, session: session)
            }
        }
        guard !Task.isCancelled else { return }
        let named = await store.unlinkedMentions(to: note)
        guard !Task.isCancelled else { return }
        mentions = named
        if !phases.isEmpty { phases = phases.filter { id, _ in named.contains { $0.id == id } } }
    }

    /// Makes a mention a `[[link]]`. Its row waits for the index to find the
    /// link, then goes up to the backlinks (`load`).
    func link(_ mention: UnlinkedMention, in store: VaultStore) async {
        phases[mention.id] = .linking
        if await !store.linkMention(mention) { phases[mention.id] = .failed }
    }

    /// The linked mentions leave their list and come in among the backlinks,
    /// in one movement.
    private func welcome(_ arrived: Set<String>, among found: [Backlink], session: MacSession) {
        PageFold.perform(.row) {
            incoming = found
            mentions.removeAll { arrived.contains($0.id) }
            fresh = arrived
            arrived.forEach { phases[$0] = nil }
            session.backlinksOpen = true
        }
        Task {
            try? await Task.sleep(for: .seconds(1.5))
            fresh.subtract(arrived)
        }
    }
}

/// What stands under a note's text: its backlinks, then its unlinked mentions.
struct NoteFoot: View {
    let path: String
    let links: NoteLinks

    var body: some View {
        if links.incoming.isEmpty, links.mentions.isEmpty {
            Color.clear.frame(height: 1)
        } else {
            VStack(alignment: .leading, spacing: FootMetrics.between) {
                if !links.incoming.isEmpty {
                    IncomingBacklinks(page: path, links: links.incoming, fresh: links.fresh).transition(.foldReveal)
                }
                if !links.mentions.isEmpty {
                    UnlinkedMentionsPanel(page: path, links: links).transition(.foldReveal)
                }
            }
            .padding(.top, FootMetrics.top)
        }
    }
}
