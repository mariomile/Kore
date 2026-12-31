import SwiftUI
import UIKit

/// The editing a selection needs from the note's editor.
@MainActor protocol BlockEditing: AnyObject {
    /// The block starting on the line at `location`: that line and the deeper lines under it.
    func blockRange(at location: Int) -> NSRange
    /// `blockRange` of many at once, the note's code blocks read only once.
    func blockRanges(at locations: [Int]) -> [NSRange]
    /// The note's code blocks.
    var fences: [NSRange] { get }
    /// The sections folded shut, each from its title on.
    var shut: [NSRange] { get }
    /// The table, code block, post card or callout `location` is anywhere in.
    func wholeBlock(at location: Int) -> NSRange?
    /// Whether all of `blocks` have a place to go up or down.
    func canMove(_ blocks: [NSRange], up: Bool) -> Bool
    /// Takes `blocks` together past the block above or below them, all of them
    /// or none; where each starts then, nil when they stay.
    func move(_ blocks: [NSRange], up: Bool) -> [Int]?
    /// Runs a keyboard-toolbar action on the block at `location`; the block's start after it.
    func runOnBlock(_ action: FormatBar.Action, at location: Int) -> Int
    /// Moves the text at `ranges` (branches, in text order) to the end of `note`, in that order.
    func moveBranches(_ ranges: [NSRange], to note: NoteSummary)
    /// The text changed under the editor: restyle, save, refresh.
    func blocksEdited()
    func setDone(_ box: NSRange, in view: UITextView) -> Bool?
    func notes(matching query: String) -> [NoteSummary]
    /// Zooms the page into the block at `location` (a page opens).
    func zoomBlock(at location: Int)
    /// Makes one page of `blocks`, in text order (a bullet ending in `^page-…`).
    func makePage(of blocks: [NSRange])
    /// `edits` are about to change the open page's own line: it closes first.
    func leavePage(changedBy edits: [BlockOps.Edit])
    /// Asks the AI about the text of the blocks starting at `starts`.
    func askAI(blocks starts: [Int])
    /// No line is the caret's while blocks are selected: its Markdown hides.
    func hideCaretLine()
    /// Copies a `[[note#^id]]` link to the block at `location`, giving it an
    /// id first when it has none; false for blocks a link can't name.
    func copyLink(at location: Int) -> Bool
    /// Opens the words of the X post at `start` for editing, in its card.
    func editWords(at start: Int)
}

/// "The editor with selected blocks", for the action bar (block-selection-store.ts).
/// The daily pager keeps several editors alive; a new selection in one drops the other's.
@MainActor
@Observable
final class BlockSelectionModel {
    static let shared = BlockSelectionModel()

    struct State: Equatable {
        var count = 0
        /// The shared kind, nil when the selection mixes kinds or is none of
        /// them (a table, a post card, a diagram).
        var kind: BlockKind?
        var canIndent = false
        var canOutdent = false
        var canMoveUp = false
        var canMoveDown = false
        /// The only selected block is a page (it opens; any other zooms).
        var isPage = false
        var hasPage = false
        /// The only selected block is a saved X post, and whether it has words.
        var isPost = false
        var hasWords = false
        /// The date every selected block carries (`YYYY-MM-DD`), else nil.
        var date: String?
    }

    private(set) var state = State()
    /// Blocks are selected. Kept apart from the count, so a slide that adds a
    /// block at every step redraws the number and not every page that asks.
    private(set) var active = false
    /// The sheet open over the selection (Turn into, Move, Date, More), from
    /// the bar or the block's hold menu; `BlockActionSheets` presents it. It
    /// ends with the selection, so the next one never opens on a sheet.
    var sheet: BlockActionBar.Sheet?
    @ObservationIgnored private(set) weak var owner: BlockSelector?

    func publish(_ state: State, from selector: BlockSelector) {
        if let owner, owner !== selector { owner.clear() }
        owner = state.count > 0 ? selector : nil
        if owner == nil { sheet = nil }
        withAnimation(.smooth(duration: 0.3).reduced(ReduceMotion.isOn)) {
            if active != (owner != nil) { active = owner != nil }
            self.state = state
        }
    }

    /// The count while a finger slides along the rings: what the selection
    /// allows is published once it lifts.
    func count(_ count: Int) { state.count = count }

    func release(_ selector: BlockSelector) {
        guard owner === selector else { return }
        owner = nil
        sheet = nil
        withAnimation(.smooth(duration: 0.3).reduced(ReduceMotion.isOn)) {
            active = false
            state = State()
        }
    }
}
