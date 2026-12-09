import type { Node as ProseMirrorNode } from '@prosekit/pm/model'
import { Plugin, PluginKey, TextSelection } from '@prosekit/pm/state'
import { Decoration, DecorationSet, type EditorView } from '@prosekit/pm/view'
import { isIsoDate } from '@kore/utils'
import { memoByNode } from './node-memo'
import {
  drawTextblocks,
  updateTextblocks,
  withoutTouched,
  type TextblockDecorator,
} from './textblock-decorations'

/**
 * Dates typed as plain text (`2026-11-16`, the shape agents write) draw as
 * the same chip a `[[2026-11-16]]` link does. The markdown keeps the text:
 * the chip is a widget decoration and the date's characters are hidden
 * behind it until the caret touches them, the reveal-on-caret rule link
 * cards and callout markers use. A click on the chip puts the caret after
 * the date, revealing it to edit.
 */

/** Marks a plain date may carry and still read as a date, not as code or a link. */
export const PLAIN_MARKS: ReadonlySet<string> = new Set([
  'mdStrong',
  'mdEm',
  'mdDel',
  'mdHighlight',
])

/**
 * A free-standing `YYYY-MM-DD`: not part of a longer token such as a
 * timestamp (`2026-11-16T09:00`), a version, a path or a file name.
 */
const BARE_DATE = /(?<![\w./:@#-])\d{4}-\d{2}-\d{2}(?![\w/:@-]|\.\w)/g

/** Where a plain date sits, as offsets into a text. */
export interface DateRange {
  readonly start: number
  readonly end: number
  readonly date: string
}

/** Every free-standing calendar date in `text`. */
export function bareDateRanges(text: string): DateRange[] {
  const found: DateRange[] = []
  for (const match of text.matchAll(BARE_DATE)) {
    if (isIsoDate(match[0])) {
      found.push({ start: match.index, end: match.index + match[0].length, date: match[0] })
    }
  }
  return found
}

/** The plain dates of one textblock, as offsets into its content. */
const textblockDates = memoByNode((block: ProseMirrorNode): readonly DateRange[] => {
  if (block.type.spec.code === true) {
    return []
  }
  const found: DateRange[] = []
  block.forEach((child, offset) => {
    if (!child.isText || !child.marks.every((mark) => PLAIN_MARKS.has(mark.type.name))) {
      return
    }
    for (const range of bareDateRanges(child.text ?? '')) {
      found.push({ start: offset + range.start, end: offset + range.end, date: range.date })
    }
  })
  return found
})

/** A chip in front of each plain date of `block`, and its characters hidden behind it. */
function blockDecorations(
  block: ProseMirrorNode,
  pos: number,
  label: (date: string) => string,
): Decoration[] {
  const decorations: Decoration[] = []
  for (const range of textblockDates(block)) {
    const start = pos + 1 + range.start
    const end = pos + 1 + range.end
    const text = label(range.date)
    decorations.push(
      Decoration.widget(start, chipWidget(range.date, text, end - start), {
        side: -1,
        ignoreSelection: true,
        key: `date-chip:${range.date}:${text}`,
      }),
      Decoration.inline(start, end, { class: 'kore-date-source' }),
    )
  }
  return decorations
}

/** Every plain date's chip, as if the caret touched none of them. */
const dateChipKey = new PluginKey<DecorationSet>('kore-date-chips')

function dateChipElement(date: string, label: string): HTMLElement {
  const chip = document.createElement('span')
  chip.className = 'kore-date-chip'
  chip.contentEditable = 'false'
  chip.dataset['date'] = date
  chip.textContent = label
  return chip
}

function chipWidget(date: string, label: string, length: number) {
  return (view: EditorView, getPos: () => number | undefined): HTMLElement => {
    const chip = dateChipElement(date, label)
    chip.addEventListener('mousedown', (event) => {
      if (event.button !== 0) {
        return
      }
      event.preventDefault()
      const start = getPos()
      if (start === undefined) {
        return
      }
      view.focus()
      view.dispatch(
        view.state.tr.setSelection(TextSelection.create(view.state.doc, start + length)),
      )
    })
    return chip
  }
}

/**
 * The ProseMirror plugin behind `DateChips`; `label` turns a `YYYY-MM-DD`
 * into the chip's text (the user's date format).
 */
export function createDateChipPlugin(label: (date: string) => string): Plugin<DecorationSet> {
  const decorate: TextblockDecorator = (block, pos) => blockDecorations(block, pos, label)
  return new Plugin<DecorationSet>({
    key: dateChipKey,
    state: {
      init: (_config, { doc }) => drawTextblocks(doc, decorate),
      apply: (tr, previous) => updateTextblocks(previous, tr, decorate),
    },
    props: {
      decorations: (state) => {
        const chips = dateChipKey.getState(state)
        return chips === undefined ? DecorationSet.empty : withoutTouched(chips, state)
      },
    },
  })
}
