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
        let found = await store.backlinks(to: note)
        // A newer revision or another note took over while this read ran: its
        // answer is stale.
        guard !Task.isCancelled else { return }
        let arrived = Set(found.map(\.id)).intersection(phases.filter { $0.value == .linking }.keys)
        if arrived.isEmpty {
            incoming = found
        } else {
            welcome(arrived, among: found, session: session)
        }
        let named = await store.unlinkedMentions(to: note)
        guard !Task.isCancelled else { return }
        mentions = named
        phases = phases.filter { id, _ in named.contains { $0.id == id } }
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
