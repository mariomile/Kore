import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Selection, TextSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { titleLineEnd } from './inline-title-plugin'

/** A selection in the editor's JSON form (meowdown's `SelectionJSON`). */
export interface CaretSelection {
  readonly type: string
  readonly anchor: number
  readonly head: number
}

/**
 * Where a note page puts the caret when it opens focused: an exact selection
 * (the one it left on a history entry Back returned to), or `'title-end'`,
 * the end of the note's `#` title line.
 */
export type ArrivalCaret = CaretSelection | 'title-end'

/**
 * Resolve an {@link ArrivalCaret} in `doc`. A saved selection is clamped to
 * the document, which may have changed since it was saved (an edit from
 * another device or an agent); a note without a title line starts at the top.
 */
export function resolveArrivalCaret(doc: ProseMirrorNode, caret: ArrivalCaret): Selection {
  if (caret === 'title-end') {
    const end = titleLineEnd(doc)
    return end === null ? Selection.atStart(doc) : TextSelection.create(doc, end)
  }
  try {
    return Selection.fromJSON(doc, caret)
  } catch {
    const size = doc.content.size
    const clamp = (pos: number) => Math.min(Math.max(pos, 0), size)
    return TextSelection.between(doc.resolve(clamp(caret.anchor)), doc.resolve(clamp(caret.head)))
  }
}

/**
 * Put the caret at `caret`. The title end never scrolls: a page Back returns
 * to without a saved caret keeps whatever offset it restored. A saved caret
 * scrolls into view only when it is off screen, so a page whose offset came
 * back shows it where it was, and one whose offset is gone (the note is
 * shorter than it was) does not leave the caret out of sight. A note built
 * again from nothing has its offset put back after this, by `ScrollRestored`.
 */
export function placeArrivalCaret(view: EditorView, caret: ArrivalCaret): void {
  const tr = view.state.tr
    .setSelection(resolveArrivalCaret(view.state.doc, caret))
    .setMeta('addToHistory', false)
  view.dispatch(caret === 'title-end' ? tr : tr.scrollIntoView())
}
