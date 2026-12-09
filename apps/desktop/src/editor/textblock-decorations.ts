import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import type { EditorState, Transaction } from '@prosekit/pm/state'
import { DecorationSet, type Decoration } from '@prosekit/pm/view'

/**
 * Bookkeeping for plugins that draw widgets over words in a line (date chips,
 * Mention pills): each textblock's decorations come from that block alone,
 * so a keystroke redraws the block it touched, never the note.
 */

/** Build one textblock's decorations; `pos` is before the block. */
export type TextblockDecorator = (block: ProseMirrorNode, pos: number) => Decoration[]

/** `set` with every textblock between `from` and `to` drawn afresh. */
export function redrawTextblocks(
  set: DecorationSet,
  doc: ProseMirrorNode,
  from: number,
  to: number,
  decorate: TextblockDecorator,
): DecorationSet {
  let redrawn = set
  doc.nodesBetween(from, to, (node, pos) => {
    if (!node.isTextblock) {
      return true
    }
    redrawn = redrawn.remove(redrawn.find(pos, pos + node.nodeSize))
    redrawn = redrawn.add(doc, decorate(node, pos))
    return false
  })
  return redrawn
}

/** Every textblock of `doc` drawn. */
export function drawTextblocks(doc: ProseMirrorNode, decorate: TextblockDecorator): DecorationSet {
  return redrawTextblocks(DecorationSet.empty, doc, 0, doc.content.size, decorate)
}

/**
 * The stretch of the new document `tr` changed, found by comparing the two
 * documents rather than reading the steps: Meowdown sets its inline marks
 * with a step of its own whose map is empty. Unchanged nodes are shared, so
 * the comparison skips them by identity.
 */
function changedRange(tr: Transaction): [number, number] | null {
  const start = tr.doc.content.findDiffStart(tr.before.content)
  if (start === null) {
    return null
  }
  const end = tr.doc.content.findDiffEnd(tr.before.content)?.a ?? start
  return [start, Math.max(start, end)]
}

/**
 * The previous decorations carried through `tr`, with the textblocks it
 * changed drawn again.
 */
export function updateTextblocks(
  previous: DecorationSet,
  tr: Transaction,
  decorate: TextblockDecorator,
): DecorationSet {
  if (!tr.docChanged) {
    return previous
  }
  const mapped = previous.map(tr.mapping, tr.doc)
  const range = changedRange(tr)
  return range === null
    ? mapped
    : redrawTextblocks(
        mapped,
        tr.doc,
        Math.max(0, range[0] - 1),
        Math.min(tr.doc.content.size, range[1] + 1),
        decorate,
      )
}

/**
 * The decorations minus every one overlapping those the selection touches:
 * the words under the caret show as their Markdown, to edit.
 */
export function withoutTouched(set: DecorationSet, state: EditorState): DecorationSet {
  const { from, to } = state.selection
  const touched = set.find(from, to)
  if (touched.length === 0) {
    return set
  }
  const start = Math.min(...touched.map((decoration) => decoration.from))
  const end = Math.max(...touched.map((decoration) => decoration.to))
  return set.remove(set.find(start, end))
}
