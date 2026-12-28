import SwiftUI
import UIKit

/// Who wrote what in an open note (docs/agent-attribution.md): lines in a row
/// one agent wrote wear one quiet mark, its logo after the first of them,
/// while the run is inked, or for good with Show who wrote each line. The text
/// never moves for it. A tap on the mark dims the rest of the page and opens
/// the bar at its foot (`AgentInkBar`); holding a line names who wrote it. A
/// write the page does not show, such as a property, has no mark: About this
/// note and the away card name it.
@MainActor
final class AgentInkMarks {
    private weak var view: NoteTextView?
    private let path: String
    private let vault: Vault
    private let styler: MarkdownStyler
    private let chrome: NoteChromeModel
    /// Saves what is typed and not on disk yet.
    private let flush: () -> Void
    private let reader: AgentBlockReader
    private(set) var blocks: [AgentBlock] = []
    private var marks: [AgentInkMark] = []
    /// The text near the screen when the marks were last placed.
    private var near: NSRange?
    /// Where the tables, callouts and code that wear a mark begin, and how many
    /// of those are past the top of the screen.
    private var corners: [CGFloat] = []
    private var cornersAbove = 0
    /// Where each mark's line starts and where it was laid, top down.
    private var laid: [(start: Int, boxed: Bool, y: CGFloat)] = []
    private var shade: AgentInkShade?
    /// What the open mark leaves lit, in the page's own heights.
    private var lit: [ClosedRange<CGFloat>] = []
    private var pending: DispatchWorkItem?
    private var observer: NSObjectProtocol?

    init(view: NoteTextView, path: String, vault: Vault, styler: MarkdownStyler, chrome: NoteChromeModel, flush: @escaping () -> Void) {
        self.view = view
        self.path = path
        self.vault = vault
        self.styler = styler
        self.chrome = chrome
        self.flush = flush
        reader = AgentBlockReader(path: path)
        observer = NotificationCenter.default.addObserver(forName: .koreAgentInkChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        }
        styler.onReplaced = { [weak self] range, text in
            MainActor.assumeIsolated {
                guard let self, !self.blocks.isEmpty else { return }
                self.blocks = self.blocks.moved(by: range, to: text)
            }
        }
        view.onFollow = { [weak self] in self?.follow() }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }

    // MARK: Whose lines

    private var runs: [AgentRun] { AgentInk.shared.runs(touching: path) }

    /// The text changed: look again once typing settles.
    func textChanged() {
        close()
        guard !blocks.isEmpty || chrome.lineWriters != nil || !runs.isEmpty else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.refresh() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// The page may show other parts of the note: a fold, a zoom, or the caret
    /// on a line that opens one.
    func shownChanged() {
        guard !blocks.isEmpty else { return }
        DispatchQueue.main.async { [weak self] in self?.place() }
    }

    /// Finds the agents' lines in the text as it is now and marks them. A text
    /// that changes before they are found keeps the marks it has:
    /// `textChanged` reads it again.
    func refresh() {
        guard let view else { return }
        let runs = self.runs
        var others: [@Sendable () -> LineWriters] = []
        if let known = chrome.lineWriters { others.append { known } }
        guard !runs.isEmpty || !others.isEmpty else {
            reader.cancel()
            return show([])
        }
        let text = view.textStorage.string
        reader.read(text, runs: runs, others: others) { [weak self] blocks in
            guard let self, self.view?.textStorage.string == text else { return }
            self.show(blocks)
        }
    }

    private func show(_ found: [AgentBlock]) {
        blocks = found
        if let open = chrome.openInk?.block {
            if let same = found.first(where: { $0.range.location == open.range.location && $0.agent == open.agent }) { bar(for: same) } else { close() }
        }
        place()
    }

    // MARK: The marks

    /// A frame of scrolling: other lines may be near the screen now, or TextKit
    /// moved the ones on it.
    private func follow() {
        guard !blocks.isEmpty, let view else { return }
        let moved = hasMoved(in: view)
        guard moved || view.textOnScreen(around: MarkdownStyler.slice) != near || above(corners, in: view) != cornersAbove else { return }
        lay()
        if moved { view.layOutAgainSoon() }
    }

    /// The lowest mark is off its line: TextKit moved the text, or a line above
    /// was measured since. All that stands over it on the page counts in its
    /// place, so one look is enough. After a jump TextKit names no text on
    /// screen and lines stand by their heights: the look waits for the last of
    /// those (`PageFill`), as each one measured would lay every mark again.
    private func hasMoved(in view: NoteTextView) -> Bool {
        guard let low = laid.last, near != nil || view.fill?.isFull != false else { return false }
        // The note got shorter than where that line was.
        guard low.start <= view.textStorage.length else { return true }
        guard let now = spot(at: low.start, boxed: low.boxed, in: view) else { return false }
        return abs(now.y - low.y) > 0.5
    }

    /// The text may have moved: laid out first, then the marks on it.
    func place() {
        if !blocks.isEmpty { view?.layOutShown() }
        lay()
    }

    /// How many of `corners` are past the top of the screen.
    private func above(_ corners: [CGFloat], in view: NoteTextView) -> Int {
        let top = view.contentOffset.y + view.adjustedContentInset.top
        return corners.count { $0 < top }
    }

    /// `near` and the rest of the table, callout or code it ends in: what an
    /// agent wrote further down that piece has its mark up here, on its top.
    private func withTail(of near: NSRange, in text: NSString) -> NSRange {
        let foot = NSMaxRange(near)
        guard foot < text.length, blocks.contains(where: { $0.range.location >= foot }),
              let piece = styler.piece(at: text.lineRange(for: NSRange(location: foot, length: 0)), in: text)?.range,
              NSIntersectionRange(piece, near).length > 0 else { return near }
        return NSUnionRange(near, piece)
    }

    /// Puts each mark near the screen at its line, one to a line: the newest
    /// block's where two share a table or a card. A table's stands at its corner
    /// until that scrolls off the top, then at the line the agent wrote.
    private func lay() {
        guard let view, !blocks.isEmpty || !marks.isEmpty else { return }
        let text = view.textStorage.string as NSString
        near = view.textOnScreen(around: MarkdownStyler.slice)
        let unseen = blocks.isEmpty ? [] : styler.unseen(text)
        corners = []
        var worn: [Int: (block: AgentBlock, boxed: Bool)] = [:]
        let reach = near.map { withTail(of: $0, in: text) }
        for block in blocks where reach.map({ NSIntersectionRange(block.range, $0).length > 0 }) ?? true {
            guard let first = block.lines.lazy.compactMap({ self.styler.markedLine(for: text.lineRange(for: $0.range), in: text, unseen: unseen) }).first else { continue }
            var line = first.line
            if let corner = first.corner, let y = view.words(of: corner)?.firstMidY {
                corners.append(y)
                if above([y], in: view) == 0 { line = corner }
            }
            if let other = worn[line.location], other.block.atMs > block.atMs { continue }
            worn[line.location] = (block, first.corner != nil)
        }
        cornersAbove = above(corners, in: view)
        laid = []
        let placed = worn.keys.sorted().compactMap { start -> (block: AgentBlock, at: CGPoint)? in
            guard let (block, boxed) = worn[start], let at = spot(at: start, boxed: boxed, in: view) else { return nil }
            laid.append((start, boxed, at.y))
            return (block, at)
        }
        while marks.count > placed.count { marks.removeLast().removeFromSuperview() }
        for (index, one) in placed.enumerated() {
            if index == marks.count {
                let mark = AgentInkMark()
                view.addSubview(mark)
                marks.append(mark)
            }
            marks[index].show(one.block) { [weak self] in self?.toggle(one.block) }
            marks[index].center = one.at
        }
        placeShade()
    }

    /// Where the mark of the line that starts at `start` goes: in the page's
    /// margin where the words fill the line, and always beside a table, a
    /// callout or a card (`boxed`).
    private func spot(at start: Int, boxed: Bool, in view: NoteTextView) -> CGPoint? {
        let line = view.textStorage.mutableString.lineRange(for: NSRange(location: start, length: 0))
        guard let words = view.words(of: line) else { return nil }
        let margin = view.bounds.width - Tokens.space4 / 2
        return CGPoint(x: boxed ? margin : min(words.end + Tokens.space1 + AgentInkMark.side / 2, margin), y: boxed ? words.firstMidY : words.lastMidY)
    }

    // MARK: An open mark

    private func toggle(_ block: AgentBlock) {
        Haptics.selection()
        if chrome.openInk?.block == block { return close() }
        open(block)
    }

    func open(_ block: AgentBlock) {
        withAnimation(.koreSnappy) { bar(for: block) }
        placeShade()
    }

    func close() {
        guard chrome.openInk != nil else { return }
        withAnimation(.koreSnappy) { chrome.openInk = nil }
        placeShade()
    }

    private func bar(for block: AgentBlock) {
        var highest = CGFloat.infinity
        chrome.openInk = OpenInk(block: block, keep: { [weak self] in
            Haptics.selection()
            self?.close()
            AgentInk.shared.keep(Array(block.runIds))
        }, undo: { [weak self] in
            guard let self else { return }
            let runs = self.runs.filter { block.runIds.contains($0.id) }
            self.close()
            // The undo works on the file: what was just typed lands first.
            self.flush()
            let vault = self.vault, path = self.path
            Task {
                _ = await NoteWrites.shared.settled(vault.url(for: path))
                AgentInk.shared.undo(runs, in: vault).announce()
            }
        }, barTopMoved: { [weak self] top in
            // The bar never covers what it is about. Only a bar that rises can:
            // one on its way down leaves the page where the reader has it.
            guard top < highest else { return }
            highest = top
            self?.clear(block, of: top)
        })
    }

    /// Scrolls the lines around the open mark over the bar, whose top is at
    /// `top` on screen; the mark alone where they are further down its table.
    private func clear(_ block: AgentBlock, of top: CGFloat) {
        guard let view, let mark = marks.first(where: { $0.block == block }) else { return }
        let band = lit.first { $0.contains(mark.center.y) } ?? mark.frame.minY...mark.frame.maxY
        view.raise(band, above: top - Tokens.space2)
    }

    /// The page steps back around what the open mark is about: all that its
    /// Undo takes back here, else its own lines.
    private func placeShade() {
        guard let view, let open = chrome.openInk?.block else {
            shade?.leave()
            shade = nil
            lit = []
            view?.giveRaisedRoomBack()
            view?.laidOver = marks
            return
        }
        let text = view.textStorage.string as NSString, unseen = styler.unseen(text)
        lit = blocks.lit(with: open).compactMap { stretch -> ClosedRange<CGFloat>? in
            if let near, NSIntersectionRange(NSUnionRange(stretch.first, stretch.last), near).length == 0 { return nil }
            let ends = [stretch.first, stretch.last].filter { !unseen.holds($0.location) }
                .compactMap { view.words(of: text.lineRange(for: $0))?.box }
            guard let first = ends.first, let last = ends.last else { return nil }
            return (min(first.minY, last.minY) - Tokens.space1)...(max(first.maxY, last.maxY) + Tokens.space1)
        }
        let shade = self.shade ?? AgentInkShade(over: view) { [weak self] in self?.close() }
        self.shade = shade
        shade.lay(lit, colour: view.backgroundColor ?? Tokens.surfaceApp)
        view.laidOver = marks + [shade]
        // The page and the other marks under it, the open one over it.
        view.bringSubviewToFront(shade)
        if let mark = marks.first(where: { $0.block == open }) { view.bringSubviewToFront(mark) }
    }

    // MARK: A held line

    /// Who wrote the line at `location`, for the menu that holding it opens.
    func menu(at location: Int, in text: NSString) -> UIMenuElement? {
        guard location <= text.length, let found = blocks.line(in: text.lineRange(for: NSRange(location: location, length: 0))) else { return nil }
        let writer = found.line.writer
        return UIAction(title: AgentBlock.who(writer.agent, atMs: writer.atMs), image: AgentInkMark.logo(writer.agent, size: 20), identifier: .init("ink-who")) { [weak self] _ in
            self?.open(found.block)
        }
    }
}

/// The agent's logo in the page's quiet ink, a 44 pt target past the end of
/// its line: the words before it still take the caret.
final class AgentInkMark: UIButton {
    static let side: CGFloat = 18
    private static let glyph: CGFloat = 14
    private(set) var block: AgentBlock?
    private var pressed: () -> Void = {}

    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: Self.side, height: Self.side))
        tintColor = Tokens.textSecondary
        addAction(UIAction { [weak self] _ in self?.pressed() }, for: .touchUpInside)
        accessibilityIdentifier = "agent-ink-mark"
        accessibilityHint = "Shows what you can do with these lines"
    }

    required init?(coder: NSCoder) { fatalError() }

    func show(_ block: AgentBlock, pressed: @escaping () -> Void) {
        self.pressed = pressed
        guard block != self.block else { return }
        if block.agent != self.block?.agent { setImage(Self.logo(block.agent, size: Self.glyph), for: .normal) }
        self.block = block
        accessibilityLabel = "Written by \(block.who())"
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        let more = 44 - Self.side
        return bounds.inset(by: UIEdgeInsets(top: -more / 2, left: -Tokens.space1, bottom: -more / 2, right: -more)).contains(point)
    }

    /// An agent's logo in one ink, or the bot for one without.
    static func logo(_ agent: String, size: CGFloat) -> UIImage? {
        guard let name = MemoryFormat.agentMark(agent.lowercased()), let mark = UIImage(named: name) else { return UIImage.kore("Bot", size: size) }
        let fit = size / max(mark.size.width, mark.size.height)
        let drawn = CGSize(width: mark.size.width * fit, height: mark.size.height * fit)
        return UIGraphicsImageRenderer(size: CGSize(width: size, height: size), format: .preferred()).image { _ in
            mark.draw(in: CGRect(x: (size - drawn.width) / 2, y: (size - drawn.height) / 2, width: drawn.width, height: drawn.height))
        }.withRenderingMode(.alwaysTemplate)
    }
}

/// The page's own colour over all but the lines an open mark is about; a tap
/// anywhere on it closes the mark, a drag still scrolls.
private final class AgentInkShade: UIView {
    private static let strength: CGFloat = 0.68
    private let page: UIScrollView
    private var covers: [UIView] = []

    init(over page: UIScrollView, tapped: @escaping () -> Void) {
        self.page = page
        super.init(frame: .zero)
        let button = UIButton(frame: .zero, primaryAction: UIAction { _ in tapped() })
        button.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        button.accessibilityLabel = "Close"
        button.accessibilityIdentifier = "ink-close"
        addSubview(button)
        alpha = 0
        page.addSubview(self)
        UIView.animate(withDuration: Self.fade) { self.alpha = 1 }
    }

    required init?(coder: NSCoder) { fatalError() }

    private static var fade: TimeInterval { UIAccessibility.isReduceMotionEnabled ? 0 : KoreTokensGen.Motion.fade }

    /// `lit`, in the page's coordinates, stays as it is.
    func lay(_ lit: [ClosedRange<CGFloat>], colour: UIColor) {
        // Past both ends of the page: a pull past them shows no edge.
        let over = page.bounds.height
        frame = CGRect(x: 0, y: -over, width: page.bounds.width, height: page.contentSize.height + 2 * over)
        var rows: [CGRect] = []
        var top: CGFloat = 0
        for band in lit.sorted(by: { $0.lowerBound < $1.lowerBound }) {
            let (low, high) = (band.lowerBound + over, band.upperBound + over)
            if low > top { rows.append(CGRect(x: 0, y: top, width: bounds.width, height: low - top)) }
            top = max(top, high)
        }
        if top < bounds.height { rows.append(CGRect(x: 0, y: top, width: bounds.width, height: bounds.height - top)) }
        while covers.count > rows.count { covers.removeLast().removeFromSuperview() }
        while covers.count < rows.count {
            let cover = UIView()
            cover.isUserInteractionEnabled = false
            cover.alpha = Self.strength
            addSubview(cover)
            covers.append(cover)
        }
        for (cover, row) in zip(covers, rows) { (cover.frame, cover.backgroundColor) = (row, colour) }
    }

    func leave() {
        isUserInteractionEnabled = false
        UIView.animate(withDuration: Self.fade) { self.alpha = 0 } completion: { _ in self.removeFromSuperview() }
    }
}
