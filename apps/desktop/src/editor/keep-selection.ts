import type { Node } from '@prosekit/pm/model'
import { TextSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'

/**
 * Where positions of `before` land in `after`, when the two documents
 * differ only in one span (the case for an external change merged into the
 * open note). Text before the span keeps its place, text after it shifts by
 * the span's growth, and a position inside the span moves to its end. The
 * span is found once, however many positions are mapped.
 */
export function changeMapper(before: Node, after: Node): (pos: number) => number {
  const start = before.content.findDiffStart(after.content)
  const end = before.content.findDiffEnd(after.content)
  if (start === null || end === null) {
    return (pos) => pos
  }
  // Repeated text around the change can make the two scans cross; push the
  // end back so the changed span starts at `start` on both sides.
  const overlap = Math.max(0, start - Math.min(end.a, end.b))
  const endBefore = end.a + overlap
  const endAfter = end.b + overlap
  return (pos) => {
    if (pos <= start) {
      return pos
    }
    if (pos >= endBefore) {
      return pos - endBefore + endAfter
    }
    return endAfter
  }
}

/**
 * Run `replace` (a whole-document swap such as meowdown's `setMarkdown`) and
 * put the caret back where the user had it, so text arriving from another
 * device never makes it jump. Only a text selection is carried over.
 */
export function replaceKeepingSelection(view: EditorView, replace: () => void): void {
  const before = view.state.doc
  const selection = view.state.selection
  replace()
  const after = view.state.doc
  if (after === before || !(selection instanceof TextSelection)) {
    return
  }
  const size = after.content.size
  const map = changeMapper(before, after)
  const place = (pos: number) => Math.min(map(pos), size)
  const kept = TextSelection.between(
    after.resolve(place(selection.anchor)),
    after.resolve(place(selection.head)),
  )
  view.dispatch(view.state.tr.setSelection(kept).setMeta('addToHistory', false))
}
