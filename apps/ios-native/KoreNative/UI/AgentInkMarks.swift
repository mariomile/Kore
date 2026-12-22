import SwiftUI
import UIKit

/// Agent ink in a note (Tauri's line-author-shading.tsx): under the last
/// line of each stretch an inked run wrote, a mark with who and when, Keep,
/// Undo and Why. The lines a run wrote are the ones its text added over the
/// text before it (`AgentRun.addedLines`) that the note still has. The
/// mark sits in room the styler leaves under that line (`inkRoom`), so the
/// text never runs under it.
@MainActor
final class AgentInkMarks {
    private struct Mark { let line: String; let run: AgentRun }

    private weak var view: NoteTextView?
    private let path: String
    private let vault: Vault
    private let styler: MarkdownStyler
    /// Saves what is typed and not on disk yet.
    private let flush: () -> Void
    private var marks: [Mark] = []
    private var hosts: [UIHostingController<AnyView>] = []
    private var pending: DispatchWorkItem?
    private var observer: NSObjectProtocol?
    /// Room under a marked line: the mark and a little air.
    private static let room: CGFloat = 48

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
        guard !marks.isEmpty || !AgentInk.shared.runs(touching: path).isEmpty else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Finds the marked lines, makes room under them, and places the marks.
    func refresh() {
        guard let view else { return }
        let runs = AgentInk.shared.runs(touching: path)
        var next: [Mark] = []
        if !runs.isEmpty {
            let lines = (view.textStorage.string as String).components(separatedBy: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
            var taken = Set<String>()
            for run in runs {
                let added = Set(run.addedLines(path))
                guard !added.isEmpty else { continue }
                // Stretches of the run's lines (blank lines between keep a
                // stretch going); the mark goes under each stretch's last.
                var last: String?
                for line in lines {
                    if line.isEmpty { continue }
                    if added.contains(line), !taken.contains(line) {
                        last = line
                    } else if let end = last {
                        next.append(Mark(line: end, run: run))
                        taken.insert(end)
                        last = nil
                    }
                }
                if let end = last { next.append(Mark(line: end, run: run)); taken.insert(end) }
            }
        }
        marks = next
        styler.setInkRoom(Dictionary(next.map { ($0.line, Self.room) }, uniquingKeysWith: { a, _ in a }), in: view.textStorage)
        DispatchQueue.main.async { [weak self] in self?.place() }
    }

    /// Puts each mark in the room under its line.
    func place() {
        guard let view else { return }
        while hosts.count > marks.count { hosts.removeLast().view.removeFromSuperview() }
        let text = view.textStorage.string as NSString
        let width = view.bounds.width - 2 * Tokens.space4
        for (index, mark) in marks.enumerated() {
            guard let end = lineEnd(of: mark.line, in: text),
                  let position = view.position(from: view.beginningOfDocument, offset: end) else { continue }
            let caret = view.caretRect(for: position)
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
            let start = view.position(from: view.beginningOfDocument, offset: lineStart(end, in: text)).map { view.caretRect(for: $0).minX } ?? Tokens.space4
            let x = min(max(Tokens.space4, start), Tokens.space4 + 40)
            let room = width - (x - Tokens.space4)
            let fit = host.sizeThatFits(in: CGSize(width: room, height: 200))
            host.view.frame = CGRect(x: x, y: caret.maxY + 4, width: room, height: max(36, fit.height))
        }
    }

    /// Where the line holding `offset` starts.
    private func lineStart(_ offset: Int, in text: NSString) -> Int {
        text.lineRange(for: NSRange(location: max(0, offset - 1), length: 0)).location
    }

    /// Where the line reading `trimmed` ends, its last character's offset.
    private func lineEnd(of trimmed: String, in text: NSString) -> Int? {
        var location = 0
        while location < text.length {
            let line = text.lineRange(for: NSRange(location: location, length: 0))
            var content = line
            if content.length > 0, text.character(at: NSMaxRange(content) - 1) == 10 { content.length -= 1 }
            if text.substring(with: content).trimmingCharacters(in: .whitespaces) == trimmed { return NSMaxRange(content) }
            location = NSMaxRange(line)
        }
        return nil
    }
}
