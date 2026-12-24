import AppKit
import Observation
import SwiftUI

/// Outside agents in the open vault, live (Tauri's agent-presence.ts and
/// agent-show-navigator.tsx): `kore mcp` logs what they read, write and ask
/// to show, the shared feed tails that log, and this keeps the one picture
/// the capsules, the sidebar and the open editors draw.
@MainActor
@Observable
final class AgentsLive {
    /// Agents in the vault now, newest activity first.
    private(set) var picture: [AgentPresence] = []
    /// What an agent is showing in the note in front, until the person types
    /// there, presses Esc or leaves the note.
    private(set) var shown: AgentShowRequest?

    @ObservationIgnored private weak var session: MacSession?
    @ObservationIgnored private var root: URL?
    @ObservationIgnored private var book = AgentPresenceBook()
    /// The vault `book` is about: closed and opened again, it keeps its
    /// agents, as the feed picks up where it left off.
    @ObservationIgnored private var bookRoot: URL?
    @ObservationIgnored private var clock: Timer?
    @ObservationIgnored private var visibility: NSObjectProtocol?
    @ObservationIgnored private var keys: Any?
    /// One Undo at a time: a second click finds nothing left to take back.
    @ObservationIgnored private var undoing = false
    @ObservationIgnored private let feed = AgentActivityFeed.shared

    /// Follows the vault at `root` for as long as the app can be seen.
    func attach(_ session: MacSession, root: URL) {
        detach()
        self.session = session
        self.root = root
        if bookRoot != root { (book, bookRoot) = (AgentPresenceBook(), root) }
        refresh()
        feed.onEvent = { [weak self] event in
            self?.book.apply(event)
            self?.refresh()
            if event.kind == .write { GitBackup.shared.agentWrote() }
        }
        feed.onShow = { [weak self] request in self?.show(request) }
        visibility = NotificationCenter.default.addObserver(forName: NSApplication.didChangeOcclusionStateNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.follow() }
        }
        // A note never opens under the person's fingers. Escape is not typing.
        keys = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [feed] event in
            if event.keyCode != 53 { MainActor.assumeIsolated { feed.lastTypedMs = feed.now() } }
            return event
        }
        follow()
    }

    func detach() {
        feed.stop()
        if let visibility { NotificationCenter.default.removeObserver(visibility) }
        if let keys { NSEvent.removeMonitor(keys) }
        (visibility, keys, root) = (nil, nil, nil)
        shown = nil
    }

    /// Out of sight nothing is read; back in sight the feed catches up.
    private func follow() {
        guard let root else { return }
        if NSApplication.shared.occlusionState.contains(.visible) { feed.start(root: root) } else { feed.stop() }
    }

    /// The picture as of now, redrawn only when it changed. The clock runs
    /// only while time can still change it.
    private func refresh() {
        let next = book.picture(at: feed.now())
        if next != picture {
            picture = next
            changed()
        }
        if !next.changesWithTime {
            clock?.invalidate()
            clock = nil
        } else if clock == nil {
            clock = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
    }

    private func changed() {
        NotificationCenter.default.post(name: .koreAgentsChanged, object: nil)
    }

    /// The agent reading the note at `path` right now.
    func reading(_ path: String) -> String? {
        picture.first { $0.reading.contains(path) }?.agent
    }

    // MARK: Showing a note (open_note)

    /// The note opens in front, or the pane showing it takes the focus; its
    /// editor lights the passages. Kore itself never comes forward.
    private func show(_ request: AgentShowRequest) {
        guard let session, let store = session.store, VaultPath.isNote(request.path),
              FileManager.default.fileExists(atPath: store.vault.url(for: request.path).path) else { return }
        open(request.path)
        shown = request
        changed()
    }

    /// The note at `path` in front: the tab that has it, the one in front
    /// first, else a tab of its own, so the person's page stays where it was.
    func open(_ path: String) {
        guard let session, let store = session.store else { return }
        for tab in [session.tabs[session.active]] + session.tabs {
            guard let pane = tab.shown.first(where: { tab.pane($0).flatMap { session.notePath(of: $0.route) } == path }) else { continue }
            session.select(tab.id)
            return session.focusPane(pane)
        }
        session.newTab(store.daily.date(of: path).map(MacRoute.on) ?? .note(path))
    }

    /// The person took it from here: typing in the note, or Esc.
    func dismissShown() {
        guard shown != nil else { return }
        shown = nil
        changed()
    }

    /// Another page is in front: coming back finds the note as it was.
    func routeChanged() {
        guard let shown, let session, session.notePath(of: session.route) != shown.path else { return }
        dismissShown()
    }

    // MARK: Taking writes back

    /// Takes `writes` back, newest first. Each is a small edit of the file
    /// as it is now, so what was typed since stays; one whose text changed
    /// is refused and stays listed.
    func undo(_ writes: [AgentPresence.Write], of agent: String) {
        guard !undoing, let vault = session?.store?.vault else { return }
        undoing = true
        Task {
            defer { undoing = false }
            // What is typed lands first, or its save would find the note
            // changed under it.
            for path in Set(writes.map(\.path)) { _ = await NoteWrites.shared.settled(vault.url(for: path)) }
            for write in writes.reversed() {
                guard let undo = write.undo else { continue }
                do {
                    try await Task.detached(priority: .userInitiated) {
                        try vault.rewrite(write.path, undo.applied)
                    }.value
                } catch {
                    session?.notify("Undoing \(agent): \(error.localizedDescription)", failed: true)
                    return
                }
                NotificationCenter.default.post(name: .koreNoteChangedOnDisk, object: write.path)
                book.drop(write, of: agent)
                refresh()
            }
        }
    }
}

extension MacSession {
    /// Takes back `runs`, all of one agent (Tauri's UndoSittingDialog): asks
    /// first, then puts each note back as it was before them, keeping what
    /// was written since.
    func undo(_ runs: [AgentRun]) {
        guard let store, let agent = runs.first?.agent else { return }
        let notes = Set(runs.flatMap(\.paths)).count
        let one = notes == 1
        show(ConfirmDialog(title: "Undo \(agent)’s changes?",
                           message: "\(one ? "1 note goes" : "\(notes) notes go") back to how \(one ? "it was" : "they were") before \(agent) worked. What you wrote since stays.",
                           ok: "Undo changes") { [self] in putBack(runs, in: store) })
    }

    private func putBack(_ runs: [AgentRun], in store: VaultStore) {
        let vault = store.vault
        Task {
            // Saves under way land first, so the undo sees them.
            for path in Set(runs.flatMap(\.paths)) { _ = await NoteWrites.shared.settled(vault.url(for: path)) }
            let result = AgentInk.shared.undo(runs, in: vault)
            for path in result.changed {
                if Vault.present(vault.url(for: path)) { store.noteChangedOnDisk(path) } else { store.noteRemovedOnDisk(path) }
            }
            apply(await store.gone(among: result.changed.map { Departure(path: $0) }))
            notify(result.words, failed: !result.left.isEmpty)
        }
    }
}

extension Notification.Name {
    /// Who is in the vault, or what an agent is showing, changed (AgentsLive):
    /// open editors draw their marks again.
    static let koreAgentsChanged = Notification.Name("kore.mac.agentsChanged")
}
