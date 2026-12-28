import Foundation

/// One thing on screen as the accessibility tree tells it: enough to judge
/// where it stands, and nothing of XCTest, so the rules run on Linux too.
struct LayoutNode {
    enum Kind { case control, words, scroller, other }

    var kind = Kind.other
    /// What a person calls it: the same between runs.
    var name = ""
    var frame = CGRect.zero
    var children: [LayoutNode] = []
}

/// What every page owes a person, whatever it shows. Each past layout bug
/// broke one of these: a control past the window's side, two controls in one
/// place, short words cut because their box was too narrow.
enum LayoutFaults {
    /// A letter narrower than this, in points, is not drawn: its word is cut.
    private static let letter: CGFloat = 3.6
    /// Longer words are a note's own, which a list may cut.
    private static let short = 4...22
    /// Rounding, and edges that touch.
    private static let slack: CGFloat = 3
    /// A scroller lower than this holds one row and scrolls sideways: its
    /// last pill may be half shown.
    private static let strip: CGFloat = 64

    /// The faults of a page in `window`, as `rule | name`, in order, once each.
    /// `board`: the page shows lanes or a table that run past its right side.
    static func find(in page: LayoutNode, window: CGRect, board: Bool = false) -> [String] {
        var found: Set<String> = []
        var controls: [LayoutNode] = []
        collect(page, shown: window, board: board, scrolls: false, sideways: false, controls: &controls, found: &found)
        for (index, one) in controls.enumerated() {
            for other in controls[(index + 1)...] where overlap(one.frame, other.frame) {
                found.insert("two controls in one place | " + [one.name, other.name].sorted().joined(separator: " + "))
            }
        }
        return found.sorted()
    }

    /// Walks down with `shown`, the part of the window no scroller hides.
    private static func collect(_ node: LayoutNode, shown: CGRect, board: Bool, scrolls: Bool, sideways: Bool, controls: inout [LayoutNode], found: inout Set<String>) {
        var shown = shown
        let scrolls = scrolls || node.kind == .scroller
        let sideways = sideways || node.kind == .scroller && (node.frame.height < strip || board && runsPastItsRight(node))
        if node.kind == .scroller { shown = shown.intersection(node.frame) }
        // What no scroll brings up is lost past the window's foot.
        if !scrolls, node.kind == .control, !node.frame.isEmpty, node.frame.maxY > shown.maxY + slack,
           node.frame.minX < shown.maxX, node.frame.maxX > shown.minX {
            found.insert("cut at the foot | " + node.name)
        }
        if !node.frame.isEmpty, !shown.isNull, node.frame.minY >= shown.minY - 1, node.frame.maxY <= shown.maxY + 1 {
            switch node.kind {
            case .control where node.frame.intersects(shown):
                if !sideways, node.frame.minX < shown.minX - slack || node.frame.maxX > shown.maxX + slack {
                    found.insert("cut at the side | " + node.name)
                } else {
                    // The part its scroller hides is in nobody's way.
                    var seen = node
                    seen.frame = node.frame.intersection(shown)
                    controls.append(seen)
                }
            case .words where isCut(node):
                found.insert("words with no room | " + node.name)
            default: break
            }
        }
        for child in node.children { collect(child, shown: shown, board: board, scrolls: scrolls, sideways: sideways, controls: &controls, found: &found) }
    }

    /// Whole things wait past its right side and none past its left: more
    /// lanes, reached by a scroll. Any other page like that is too wide.
    private static func runsPastItsRight(_ scroller: LayoutNode) -> Bool {
        func parts(_ node: LayoutNode) -> [CGRect] { node.children.flatMap { [$0.frame] + parts($0) }.filter { !$0.isEmpty } }
        let all = parts(scroller)
        return all.contains { $0.minX > scroller.frame.maxX } && !all.contains { $0.minX < scroller.frame.minX - slack }
    }

    private static func isCut(_ words: LayoutNode) -> Bool {
        short.contains(words.name.count) && words.frame.height < 40 && words.frame.width < CGFloat(words.name.count) * letter
    }

    /// Partly over each other. One wholly inside the other is a choice: a
    /// row's own button, a field's clear mark.
    private static func overlap(_ one: CGRect, _ other: CGRect) -> Bool {
        let both = one.intersection(other)
        guard !both.isNull, both.width > slack, both.height > slack else { return false }
        return !one.insetBy(dx: -slack, dy: -slack).contains(other) && !other.insetBy(dx: -slack, dy: -slack).contains(one)
    }
}
