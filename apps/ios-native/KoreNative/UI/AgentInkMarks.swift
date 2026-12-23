import SwiftUI
import UIKit

/// Agent ink in a note (Tauri's line-author-shading.tsx): under the last
/// line of each stretch an inked run wrote, a mark with who and when, Keep,
/// Undo and Why (`InkedLines` says which lines). The mark sits in room the
/// styler leaves under that line (`inkPlaces`), so the text never runs under
/// it. A write the page does not show, such as a property, has no mark: About
/// this note and the away card name it.
@MainActor
final class AgentInkMarks {
    private weak var view: NoteTextView?
    private let path: String
    private let vault: Vault
    private let styler: MarkdownStyler
    /// Saves what is typed and not on disk yet.
    private let flush: () -> Void
    private var runs: [AgentRun] = []
    /// What `runs` wrote here, worked out again only when they change.
    private var inked: InkedLines?
    /// Those lines in the text as last read.
    private var read: (text: String, lines: InkedLines)?
    /// Counts the readings: only the latest one's marks are placed.
    private var turn = 0
    /// The parts of the note its page did not show at the last look.
    private var unseen: [NSRange] = []
    private var hosts: [UIHostingController<AnyView>] = []
    private var pending: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    init(view: NoteTextView, path: String, vault: Vault, styler: MarkdownStyler, flush: @escaping () -> Void) {
        self.view = view
        self.path = path
        self.vault = vault
        self.styler = styler
        self.flush = flush
        observer = NotificationCenter.default.addObserver(forName: .koreAgentInkChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    /// The text changed: look again once typing settles.
    func textChanged() {
        guard !styler.inkPlaces.isEmpty || !AgentInk.shared.runs(touching: path).isEmpty else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// The page may show other parts of the note: a fold, a zoom, or the caret
    /// on a line that opens one.
    func shownChanged() {
        guard let view, read != nil, styler.unseen(view.textStorage.string as NSString) != unseen else { return }
        mark()
    }

    /// Finds the runs' lines in the text as it is now and marks them. Compared
    /// line by line off the main thread; only the latest reading counts.
    func refresh() {
        guard let view else { return }
        turn += 1
        let now = AgentInk.shared.runs(touching: path)
        if now != runs { inked = nil }
        runs = now
        guard !now.isEmpty else {
            read = nil
            return mark()
        }
        let turn = self.turn, path = self.path, text = view.textStorage.string, known = inked
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let inked = known ?? InkedLines(now, path: path)
            let lines = inked.carried(to: text)
            DispatchQueue.main.async {
                guard let self, self.turn == turn else { return }
                self.inked = inked
                self.read = (text, lines)
                self.mark()
            }
        }
    }

    /// Makes room under the marked lines and places the marks. A text changed
    /// since it was read keeps the marks it has: `textChanged` reads it again.
    private func mark() {
        guard let view else { return }
        let text = view.textStorage.string
        guard read == nil || read?.text == text else { return }
        let whole = text as NSString, unseen = read == nil ? [] : styler.unseen(whole)
        self.unseen = unseen
        styler.setInkPlaces(read?.lines.places(in: text) { styler.inkSpot($0, in: whole, unseen: unseen) } ?? [], in: view.textStorage)
        DispatchQueue.main.async { [weak self] in self?.place() }
    }

    /// Puts each mark in the room under its line.
    func place() {
        guard let view else { return }
        let text = view.textStorage.string as NSString
        let unseen = styler.inkPlaces.isEmpty ? [] : styler.unseen(text)
        if !styler.inkPlaces.isEmpty { view.layOutShown() }
        // A fold or an edit since `refresh` can have put a mark's line away.
        let marks = styler.inkPlaces.compactMap { place -> (start: Int, top: CGFloat, run: AgentRun)? in
            guard place.start < text.length, !unseen.holds(place.start),
                  let run = runs.first(where: { $0.id == place.runId }),
                  let top = view.inkTop(under: text.lineRange(for: NSRange(location: place.start, length: 0))) else { return nil }
            return (place.start, top + Tokens.space1, run)
        }
        // TextKit leaves no room after a last line that ends the text: the page makes it.
        var reach: CGFloat = 0
        while hosts.count > marks.count { hosts.removeLast().view.removeFromSuperview() }
        let width = view.bounds.width - 2 * Tokens.space4
        for (index, mark) in marks.enumerated() {
            let run = mark.run
            let content = AnyView(InkMark(run: run, onKeep: { [weak self] in
                Haptics.selection()
                AgentInk.shared.keep([run.id])
                self?.refresh()
            }, onUndo: { [weak self] in
                guard let self else { return }
                // The undo works on the file: what was just typed lands first.
                self.flush()
                let vault = self.vault, path = self.path
                Task {
                    _ = await NoteWrites.shared.settled(vault.url(for: path))
                    AgentInk.shared.undo([run], in: vault).announce()
                }
            }).repaintsWithAppearance())
            let host: UIHostingController<AnyView>
            if index < hosts.count {
                host = hosts[index]
                host.rootView = content
            } else {
                host = UIHostingController(rootView: content)
                host.view.backgroundColor = .clear
                host.safeAreaRegions = []
                view.addSubview(host.view)
                hosts.append(host)
            }
            // Hugging its words, from where the line's text starts.
            let start = view.position(from: view.beginningOfDocument, offset: mark.start).map { view.caretRect(for: $0).minX } ?? Tokens.space4
            let x = min(max(Tokens.space4, start), Tokens.space4 + 40)
            let room = width - (x - Tokens.space4)
            let fit = host.sizeThatFits(in: CGSize(width: room, height: 200))
            host.view.frame = CGRect(x: x, y: mark.top, width: room, height: max(36, fit.height))
            if NSMaxRange(text.lineRange(for: NSRange(location: mark.start, length: 0))) == text.length {
                reach = host.view.frame.maxY - view.textContainerInset.top
            }
        }
        view.inkReach = reach
    }
}
