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
    /// How many parts of the note were out of sight at the last look.
    private var unseen = 0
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

    /// The caret went to another line: one inside a folded section shows it.
    func caretMoved() {
        guard let view, inked != nil, styler.unseen(view.textStorage.string as NSString).count != unseen else { return }
        refresh()
    }

    /// Finds the marked lines, makes room under them, and places the marks.
    func refresh() {
        guard let view else { return }
        let now = AgentInk.shared.runs(touching: path)
        if now != runs {
            runs = now
            inked = now.isEmpty ? nil : InkedLines(now, path: path)
        }
        let text = view.textStorage.string as NSString
        let unseen = inked == nil ? [] : styler.unseen(text)
        self.unseen = unseen.count
        let places = inked?.places(in: text as String) { styler.inkSpot($0, in: text, unseen: unseen) } ?? []
        styler.setInkPlaces(places, in: view.textStorage)
        DispatchQueue.main.async { [weak self] in self?.place() }
    }

    /// Puts each mark in the room under its line.
    func place() {
        guard let view else { return }
        let text = view.textStorage.string as NSString
        let unseen = styler.inkPlaces.isEmpty ? [] : styler.unseen(text)
        // A fold or an edit since `refresh` can have put a mark's line away.
        let marks = styler.inkPlaces.compactMap { place -> (start: Int, top: CGFloat, run: AgentRun)? in
            guard place.start < text.length, !unseen.holds(place.start),
                  let run = runs.first(where: { $0.id == place.runId }),
                  let top = view.inkTop(under: text.lineRange(for: NSRange(location: place.start, length: 0))) else { return nil }
            return (place.start, top + Tokens.space1, run)
        }
        // TextKit leaves no room after a last line that ends the text: the page makes it.
        var reach: CGFloat = 0
        defer { view.inkReach = reach }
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
    }
}
