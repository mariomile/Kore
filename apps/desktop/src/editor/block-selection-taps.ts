import type { EditorView } from '@prosekit/pm/view'
import { blockRangeAt, withBlockSelection } from './block-selection-plugin'

/** Taps while blocks are selected on touch (block-swipe.tsx). */

/** Finger travel under which a touch counts as a tap. */
export const TAP_SLOP_PX = 10

/** How far a selected block's card reaches above and below it (`.kore-block-selected::after`). */
const CARD_BLEED_Y_PX = 6

/** The element drawing the block `position` belongs to. */
export function blockElementAt(view: EditorView, position: number): HTMLElement | null {
  const range = blockRangeAt(view.state.doc, position)
  if (range === null) return null
  const node = view.nodeDOM(range.from)
  return node instanceof HTMLElement ? node : null
}

/**
 * A tap on the editor while blocks are selected, at `position` (what
 * `posAtCoords` answered) and height `y`: on a block's card it adds or drops
 * that block; beside every block (the blank page under the text, where
 * `posAtCoords` still answers the nearest one) it clears the selection.
 */
export function tapSelection(view: EditorView, position: number | null, y: number): void {
  const box =
    position === null ? undefined : blockElementAt(view, position)?.getBoundingClientRect()
  const onCard =
    box !== undefined && y >= box.top - CARD_BLEED_Y_PX && y <= box.bottom + CARD_BLEED_Y_PX
  view.dispatch(
    withBlockSelection(
      view.state.tr,
      onCard && position !== null ? { type: 'toggle', anchor: position } : { type: 'clear' },
    ),
  )
}

/** The nearest ancestor that scrolls: the note's page around the editor. */
function scrollerOf(element: HTMLElement): HTMLElement | null {
  for (let node = element.parentElement; node !== null; node = node.parentElement) {
    const { overflowY } = getComputedStyle(node)
    if (overflowY === 'auto' || overflowY === 'scroll') return node
  }
  return null
}

/**
 * Calls `onTap` for every tap on the page around `editor` (its margins, the
 * space above and under the note) but outside the editor itself. Only the
 * note's own scroller counts: the block action bar and its sheets sit
 * outside it, so their taps never reach `onTap`. Returns the unsubscribe.
 */
export function watchOutsideTaps(editor: HTMLElement, onTap: () => void): () => void {
  const page = scrollerOf(editor)
  if (page === null) return () => {}
  let start: { x: number; y: number } | null = null
  const onStart = (event: TouchEvent): void => {
    const touch = event.touches[0]
    const target = event.target
    start =
      event.touches.length === 1 &&
      touch !== undefined &&
      target instanceof Node &&
      !editor.contains(target) &&
      page.contains(target)
        ? { x: touch.clientX, y: touch.clientY }
        : null
  }
  const onEnd = (event: TouchEvent): void => {
    const from = start
    start = null
    const touch = event.changedTouches[0]
    if (from === null || touch === undefined) return
    if (Math.hypot(touch.clientX - from.x, touch.clientY - from.y) > TAP_SLOP_PX) return
    onTap()
  }
  window.addEventListener('touchstart', onStart, { passive: true, capture: true })
  window.addEventListener('touchend', onEnd, { passive: true, capture: true })
  return () => {
    window.removeEventListener('touchstart', onStart, { capture: true })
    window.removeEventListener('touchend', onEnd, { capture: true })
  }
}
