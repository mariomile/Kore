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
    /// The page and the vault's revision these were read at, and when.
    @ObservationIgnored private(set) var read: (path: String, revision: Int, at: Date)?
    /// When a change in the vault last asked for them again.
    @ObservationIgnored private var asked: Date?

    func load(_ note: NoteSummary, from store: VaultStore, session: MacSession) async {
        let revision = store.revision
        // Not called once a newer revision or another note took over.
        await store.backlinks(to: note) { found in
            // Only a mention being linked needs a pass over the incoming sources.
            var arrived = Set(phases.compactMap { id, phase in phase == .linking ? id : nil })
            if !arrived.isEmpty { arrived.formIntersection(found.lazy.map(\.id)) }
            if arrived.isEmpty {
                if incoming != found { incoming = found }
            } else {
                welcome(arrived, among: found, session: session)
            }
        }
        guard !Task.isCancelled else { return }
        let named = await store.unlinkedMentions(to: note)
        guard !Task.isCancelled else { return }
        // Setting them draws every row again.
        if mentions != named { mentions = named }
        read = (note.path, revision, Date())
        if !phases.isEmpty { phases = phases.filter { id, _ in named.contains { $0.id == id } } }
    }

    /// The first change is read at once; one soon after another waits for
    /// the run to end, as when another app writes note after note.
    func waitForQuiet() async {
        let now = Date(), before = asked ?? .distantPast, last = read?.at ?? .distantPast
        asked = now
        guard Self.waits(sinceAsked: now.timeIntervalSince(before), sinceRead: now.timeIntervalSince(last),
                         linking: phases.values.contains(.linking)) else { return }
        try? await Task.sleep(for: .seconds(2))
    }

    /// A run that goes on for hours is still read every ten seconds, and a
    /// mention being linked never waits to come up.
    static func waits(sinceAsked: TimeInterval, sinceRead: TimeInterval, linking: Bool) -> Bool {
        sinceAsked < 2 && sinceRead < 10 && !linking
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

/// Reads a page's links as it opens and after a change in the vault, once for
/// a run of changes. A page out of sight reads when it is back.
struct ReadsNoteLinks: ViewModifier {
    let note: NoteSummary
    let links: NoteLinks
    @Environment(MacSession.self) private var session
    @Environment(VaultStore.self) private var store
    @Environment(\.pageVisibility) private var visibility

    private struct Asked: Equatable {
        let path: String
        let revision: Int?
    }

    func body(content: Content) -> some View {
        content.task(id: Asked(path: note.path, revision: visibility.front ? store.revision : nil)) {
            if let read = links.read, read.path == note.path {
                guard visibility.front, read.revision != store.revision else { return }
                await links.waitForQuiet()
                guard !Task.isCancelled else { return }
            }
            await links.load(note, from: store, session: session)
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
