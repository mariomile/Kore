import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Selection, TextSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'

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

function isBlankParagraph(node: ProseMirrorNode): boolean {
  if (node.type.name !== 'paragraph') {
    return false
  }
  let blank = true
  node.forEach((child) => {
    if (!child.isText || (child.text ?? '').trim() !== '') {
      blank = false
    }
  })
  return blank
}

/**
 * The position at the end of the note's `#` title line — an H1 behind blank
 * paragraphs only, the rule `findNoteTitle` reads off the DOM — or `null`
 * when the note has none. Stops at the first non-blank block, so it costs the
 * same on any note length.
 */
export function titleLineEnd(doc: ProseMirrorNode): number | null {
  let offset = 0
  for (let index = 0; index < doc.childCount; index += 1) {
    const child = doc.child(index)
    if (child.type.name === 'heading' && child.attrs['level'] === 1) {
      return offset + 1 + child.content.size
    }
    if (!isBlankParagraph(child)) {
      return null
    }
    offset += child.nodeSize
  }
  return null
}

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
 * back shows it where it was, and one whose offset did not (a note remounted
 * cold) does not leave the caret out of sight.
 */
export function placeArrivalCaret(view: EditorView, caret: ArrivalCaret): void {
  const tr = view.state.tr
    .setSelection(resolveArrivalCaret(view.state.doc, caret))
    .setMeta('addToHistory', false)
  view.dispatch(caret === 'title-end' ? tr : tr.scrollIntoView())
}
