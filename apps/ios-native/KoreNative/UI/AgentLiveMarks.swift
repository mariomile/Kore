import SwiftUI
import UIKit

/// An agent in the open note (Tauri's agent-show-plugin.ts and
/// agent-live-plugin.ts). Show: passages an agent named with `open_note` are
/// scrolled to and lit under the accent wash, which sweeps in and fades, the
/// way a search result's words are. Live: the lines an agent write just
/// added resolve from under the page (a wipe in the accent that settles into
/// the ink), with the agent's avatar and a caret riding the last line while
/// it writes. Nothing is written to the file: these are overlays under or
/// over the text, which the first keystroke puts away.
@MainActor
final class AgentLiveMarks {
    private weak var view: NoteTextView?
    private let path: String
    private var observers: [NSObjectProtocol] = []
    private var overlays: [UIView] = []
    private var shownId = 0
    /// Cloud writes older than this were there before the note opened.
    private var seenMs = Int64(Date().timeIntervalSince1970 * 1000)
    /// How long a write counts as just arrived: the motion plays inside it.
    private static let freshMs: Int64 = 2_500

    init(view: NoteTextView, path: String) {
        self.view = view
        self.path = path
        AgentActivityFeed.shared.visiblePath = path
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .koreAgentShow, object: nil, queue: .main) { [weak self] note in
            let target = note.object as? String
            MainActor.assumeIsolated { if target == self?.path { self?.takeShow() } }
        })
        observers.append(center.addObserver(forName: .koreAgentWrote, object: nil, queue: .main) { [weak self] note in
            let target = note.object as? String
            guard let event = note.userInfo?["event"] as? AgentActivityEvent else { return }
            MainActor.assumeIsolated { if target == self?.path { self?.live(agent: event.agent, lines: event.lines) } }
        })
        observers.append(center.addObserver(forName: .koreAgentInkChanged, object: nil, queue: .main) { [weak self] _ in
            // After the editor has taken the change and laid it out: asking
            // for line rects first laid the page out with the old room.
            DispatchQueue.main.async { MainActor.assumeIsolated { self?.cloudWrites() } }
        })
    }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    /// The note is on screen: a show request waiting for it lights now.
    func appeared() { takeShow() }

    func disappeared() {
        if AgentActivityFeed.shared.visiblePath == path { AgentActivityFeed.shared.visiblePath = nil }
        clear(animated: false)
    }

    /// The user typed: the show is understood and put away.
    func typed() {
        AgentActivityFeed.shared.lastTypedMs = Int64(Date().timeIntervalSince1970 * 1000)
        if !overlays.isEmpty { clear(animated: true) }
    }

    // MARK: Show

    private func takeShow() {
        guard let request = IntentInbox.shared.show, request.path == path, request.id != shownId, let view else { return }
        IntentInbox.shared.show = nil
        shownId = request.id
        let ranges = AgentActivity.passageRanges(in: view.textStorage.string, passages: request.passages)
        guard let first = ranges.first, let last = ranges.last else { return }
        clear(animated: false)
        view.reveal(first.location)
        // After the scroll has settled, like a search result.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in
            guard let self, let view = self.view else { return }
            let reduce = UIAccessibility.isReduceMotionEnabled
            for range in ranges {
                for rect in self.rects(of: range, in: view) {
                    let wash = UIView(frame: rect.insetBy(dx: -2, dy: 0))
                    wash.backgroundColor = Tokens.accentSoft
                    wash.layer.cornerRadius = 4
                    wash.isUserInteractionEnabled = false
                    // Under the text, never over it.
                    view.insertSubview(wash, at: 0)
                    self.overlays.append(wash)
                    if !reduce {
                        // Swept in once, left to right.
                        let full = wash.frame
                        wash.frame.size.width = 0
                        UIView.animate(withDuration: 0.7, delay: 0, options: [.curveEaseOut]) { wash.frame = full }
                    }
                }
            }
            self.addAvatar(request.agent, after: last, in: view)
            // Away on its own after a while; typing puts it away sooner.
            let id = request.id
            DispatchQueue.main.asyncAfter(deadline: .now() + 6) { [weak self] in
                if self?.shownId == id { self?.clear(animated: true) }
            }
        }
    }

    // MARK: Live

    /// Agent writes Kore Cloud's feed pulled while the note is open.
    private func cloudWrites() {
        let now = Int64(Date().timeIntervalSince1970 * 1000)
        for write in AgentInk.shared.writes where write.path == path && write.atMs > seenMs && now - write.atMs < Self.freshMs * 4 {
            seenMs = max(seenMs, write.atMs)
            let lines = AgentRun(id: "live", agent: write.agent, writes: [write]).addedLines(path)
            live(agent: write.agent, lines: lines)
        }
    }

    /// Plays the write-in over the lines that arrived. The editor reloads the
    /// file when it changes, so the lines may take a moment to be on the page.
    private func live(agent: String, lines: [String], attempt: Int = 0) {
        guard let view, !lines.isEmpty else { return }
        let text = view.textStorage.string as NSString
        var ranges: [NSRange] = []
        var location = 0
        let wanted = Set(lines)
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            var content = line
            while content.length > 0, [10, 13].contains(text.character(at: NSMaxRange(content) - 1)) { content.length -= 1 }
            if wanted.contains(text.substring(with: content).trimmingCharacters(in: .whitespaces)) { ranges.append(content) }
            location = NSMaxRange(line)
        }
        guard let last = ranges.last else {
            if attempt < 6 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.live(agent: agent, lines: lines, attempt: attempt + 1) } }
            return
        }
        let reduce = UIAccessibility.isReduceMotionEnabled
        let page = view.backgroundColor ?? Tokens.surfaceApp
        let before = overlays.count
        for range in ranges {
            for rect in rects(of: range, in: view) {
                let wash = UIView(frame: rect.insetBy(dx: -2, dy: 0))
                wash.backgroundColor = Tokens.accentSoft
                wash.layer.cornerRadius = 4
                wash.isUserInteractionEnabled = false
                view.insertSubview(wash, at: 0)
                overlays.append(wash)
                UIView.animate(withDuration: 1.6, delay: 0.6, options: [.curveEaseOut]) { wash.alpha = 0 }
                guard !reduce else { continue }
                // The words resolve left to right: the page's own colour wipes off them.
                let cover = UIView(frame: rect.insetBy(dx: -2, dy: 0))
                cover.backgroundColor = page
                cover.isUserInteractionEnabled = false
                view.addSubview(cover)
                overlays.append(cover)
                UIView.animate(withDuration: 0.9, delay: 0, options: [.curveEaseOut]) {
                    cover.frame.origin.x = cover.frame.maxX
                    cover.frame.size.width = 0
                }
            }
        }
        addAvatar(agent, after: last, in: view, writing: true)
        // Once the motion has played the text is the page's again: the
        // overlays go, and the avatar with its caret steps away.
        let made = Array(overlays[before...])
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.4) { [weak self] in
            for overlay in made {
                UIView.animate(withDuration: 0.3, animations: { overlay.alpha = 0 }, completion: { _ in overlay.removeFromSuperview() })
            }
            self?.overlays.removeAll { view in made.contains { $0 === view } }
        }
    }

    // MARK: Drawing

    private final class AvatarHost: UIView {}

    /// The agent's avatar where `range` ends, with an accent caret in front
    /// while it writes.
    private func addAvatar(_ agent: String, after range: NSRange, in view: NoteTextView, writing: Bool = false) {
        guard let rect = rects(of: range, in: view).last else { return }
        let size: CGFloat = 20
        let host = AvatarHost(frame: CGRect(x: rect.maxX + Tokens.space2 + (writing ? 6 : 0), y: rect.midY - size / 2, width: size + 8, height: size))
        host.isUserInteractionEnabled = false
        if writing {
            let caret = UIView(frame: CGRect(x: -6, y: 1, width: 2, height: size - 2))
            caret.backgroundColor = Tokens.accent
            caret.layer.cornerRadius = 1
            host.addSubview(caret)
            if !UIAccessibility.isReduceMotionEnabled {
                UIView.animate(withDuration: 0.5, delay: 0, options: [.repeat, .autoreverse]) { caret.alpha = 0.15 }
            }
        }
        let tile = UIHostingController(rootView: AgentTile(agent: agent.lowercased(), size: size).repaintsWithAppearance())
        tile.view.backgroundColor = .clear
        tile.view.frame = CGRect(x: 0, y: 0, width: size, height: size)
        host.addSubview(tile.view)
        view.addSubview(host)
        overlays.append(host)
        host.accessibilityLabel = "\(agent) wrote this"
    }

    private func rects(of range: NSRange, in view: NoteTextView) -> [CGRect] {
        guard let start = view.position(from: view.beginningOfDocument, offset: range.location),
              let end = view.position(from: start, offset: range.length),
              let span = view.textRange(from: start, to: end) else { return [] }
        return view.selectionRects(for: span).map(\.rect).filter { $0.width > 0 }
    }

    private func clear(animated: Bool) {
        let gone = overlays
        overlays = []
        for overlay in gone {
            if animated {
                UIView.animate(withDuration: 0.4, animations: { overlay.alpha = 0 }, completion: { _ in overlay.removeFromSuperview() })
            } else {
                overlay.removeFromSuperview()
            }
        }
    }
}
