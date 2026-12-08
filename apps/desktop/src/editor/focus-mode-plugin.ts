import { Plugin, type EditorState } from '@prosekit/pm/state'
import { Decoration, DecorationSet } from '@prosekit/pm/view'
import { countWords, reportFocusWords } from '@/lib/focus-mode'

/** How long typing must pause before the word count is refreshed. */
const COUNT_DELAY_MS = 300

/** The top-level block holding the caret, marked so focus mode can keep it lit. */
function currentBlock(state: EditorState): DecorationSet {
  const { $head } = state.selection
  if ($head.depth === 0) {
    return DecorationSet.empty
  }
  const from = $head.before(1)
  return DecorationSet.create(state.doc, [
    Decoration.node(from, from + $head.node(1).nodeSize, { class: 'kore-focus-current' }),
  ])
}

/**
 * Focus mode inside one editor, mounted only while focus mode is on: marks
 * the block being written (the CSS dims the rest of a focused editor) and
 * reports the note's word count when typing pauses, never per keystroke.
 */
export function createFocusModePlugin(): Plugin {
  return new Plugin({
    props: {
      // Scopes the dimming CSS to this editor while focus mode is on.
      attributes: { class: 'kore-focus-editor' },
      decorations: currentBlock,
    },
    view: (editorView) => {
      let timer: ReturnType<typeof setTimeout> | null = null
      let focused = false
      const count = (): void => {
        timer = null
        if (editorView.isDestroyed || !editorView.hasFocus()) return
        const { doc } = editorView.state
        reportFocusWords(countWords(doc.textBetween(0, doc.content.size, ' ', ' ')))
      }
      const schedule = (): void => {
        if (timer !== null) clearTimeout(timer)
        timer = setTimeout(count, COUNT_DELAY_MS)
      }
      return {
        // Counted when this editor gains focus (its note becomes the one
        // being written) and when its text changes.
        update: (view, previous) => {
          const hasFocus = view.hasFocus()
          if (hasFocus && (!focused || view.state.doc !== previous.doc)) {
            schedule()
          }
          focused = hasFocus
        },
        destroy: () => {
          if (timer !== null) clearTimeout(timer)
        },
      }
    },
  })
}
