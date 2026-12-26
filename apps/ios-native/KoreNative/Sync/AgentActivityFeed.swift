import Foundation

/// Tails the vault's agent activity log while the app is in front, as
/// Tauri's AgentActivityFeed and agent-show store do: a write is announced
/// to the open note, a show waits for a polite moment (the user has not
/// typed for 4 s, the newest request wins, one still waiting after a
/// minute is dropped) and is then handed to the app to open and light.
@MainActor
final class AgentActivityFeed {
    static let shared = AgentActivityFeed()
    static let typingGraceMs: Int64 = 4_000
    static let expiresMs: Int64 = 60_000
    /// Events older than this when read are history, not presence.
    static let recentMs: Int64 = 60_000

    /// The note on screen, so a show for it lights in place.
    var visiblePath: String?
    /// When the user last typed in a note.
    var lastTypedMs: Int64 = 0
    /// Every event, as it is read (who is in the vault now).
    var onEvent: (AgentActivityEvent) -> Void = { _ in }
    /// The app opens the note and lights the passages.
    var onShow: (AgentShowRequest) -> Void = { _ in }
    var now: () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) }

    private var root: URL?
    private var offset: UInt64 = 0
    private var timer: Timer?
    private var reading = false
    private var pending: AgentShowRequest?
    private var nextId = 1

    func start(root: URL) {
        stop()
        // The same vault picks up where it left off; another one's request is not for it.
        if root != self.root { offset = 0; pending = nil; reading = false }
        self.root = root
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        tick()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    private func tick() {
        deliverIfDue()
        guard let root, !reading else { return }
        reading = true
        let from = offset
        let since = now() - Self.recentMs
        Task.detached(priority: .utility) { [weak self] in
            let chunk = AgentActivity.read(root: root, since: from)
            let events = AgentActivity.parse(chunk.text, since: since)
            await self?.took(events, chunk.offset, from: root)
        }
    }

    private func took(_ events: [AgentActivityEvent], _ next: UInt64, from source: URL) {
        guard source == root else { return }
        reading = false
        offset = next
        for event in events {
            onEvent(event)
            switch event.kind {
            case .write:
                NotificationCenter.default.post(name: .koreAgentWrote, object: event.path, userInfo: ["event": event])
            case .show:
                pending = AgentShowRequest(id: nextId, agent: event.agent, path: event.path, passages: event.passages, atMs: event.atMs)
                nextId += 1
            case .read:
                break
            }
        }
        deliverIfDue()
    }

    private func deliverIfDue() {
        guard let request = pending else { return }
        let at = now()
        if at - request.atMs > Self.expiresMs { pending = nil; return }
        guard at - lastTypedMs >= Self.typingGraceMs else { return }
        pending = nil
        onShow(request)
    }
}

extension Notification.Name {
    /// An agent write the log reported: `object` is the note's path, `userInfo["event"]` the event.
    static let koreAgentWrote = Notification.Name("koreAgentWrote")
    /// A show request is waiting for the note at `object` (its path).
    static let koreAgentShow = Notification.Name("koreAgentShow")
}
