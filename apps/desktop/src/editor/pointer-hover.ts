import { useLayoutEffect, useMemo, type RefObject } from 'react'
import { definePlugin } from '@prosekit/core'
import { useExtension } from '@meowdown/react'
import { Plugin } from '@prosekit/pm/state'

/**
 * Hover in the editor that the pointer did not cause. The link card, the
 * link popover and the block and table handles open on pointer events, and
 * the engine also fires those when the pointer rests and the content moves
 * under it (a scroll, typing, a page change). Two rules keep hover to a
 * pointer that moved:
 *
 * - a `mouseover` from a resting pointer never reaches the editor, so a link
 *   scrolling under the pointer opens nothing ({@link RestingPointerGuard});
 * - a note that leaves the screen is told the pointer left it
 *   ({@link useEditorHoverRelease}).
 */

let lastMove: { x: number; y: number } | null = null
let lastMoveChangedPlace = false
let tracking = false

/** Follows the pointer over the whole window, from the first editor on. */
function trackPointerMoves(): void {
  if (tracking) return
  tracking = true
  window.addEventListener(
    'mousemove',
    (event) => {
      lastMoveChangedPlace =
        lastMove === null || event.clientX !== lastMove.x || event.clientY !== lastMove.y
      lastMove = { x: event.clientX, y: event.clientY }
    },
    // Capture on the window: before any editor's own listener sees the move.
    { capture: true, passive: true },
  )
}

/**
 * Whether a `mouseover` or `mousemove` comes from a pointer that did not
 * move: the engine re-targets a resting pointer and reports it where its
 * last move left it. A real move reports its new place on every event of it,
 * the `mouseover` first.
 */
function pointerRests(event: MouseEvent): boolean {
  if (lastMove === null || event.buttons !== 0) return false
  if (event.type === 'mousemove') return !lastMoveChangedPlace
  return event.clientX === lastMove.x && event.clientY === lastMove.y
}

/** The `mouseover` events this module sends itself, which must get through. */
const resumed = new WeakSet<Event>()

/**
 * Keeps a resting pointer's `mouseover` from the editor, and hands the
 * editor one for the element under the pointer on its first real move, so a
 * link the page stopped under still opens its card once the pointer stirs.
 * Leaving stays untouched: a card closes when its link scrolls away.
 */
function createRestingPointerPlugin(): Plugin {
  return new Plugin({
    view: ({ dom }) => {
      let held = false
      const hold = (event: MouseEvent): void => {
        if (resumed.has(event)) return
        held = pointerRests(event)
        if (held) event.stopPropagation()
      }
      const resume = (event: MouseEvent): void => {
        if (!held || pointerRests(event)) return
        held = false
        const over = new MouseEvent('mouseover', {
          bubbles: true,
          clientX: event.clientX,
          clientY: event.clientY,
        })
        resumed.add(over)
        event.target?.dispatchEvent(over)
      }
      trackPointerMoves()
      // Capture on the editor's own element: ahead of ProseMirror's listeners
      // there, whatever order the plugins sit in.
      dom.addEventListener('mouseover', hold, { capture: true })
      dom.addEventListener('mousemove', resume, { capture: true })
      return {
        destroy: () => {
          dom.removeEventListener('mouseover', hold, { capture: true })
          dom.removeEventListener('mousemove', resume, { capture: true })
        },
      }
    },
  })
}

/** Mounts the resting-pointer rule inside an editor (a `NoteEditor` child). */
export function RestingPointerGuard(): null {
  useExtension(useMemo(() => definePlugin(createRestingPointerPlugin()), []))
  return null
}

/**
 * Tell every editor under `container` that the pointer left it. The three
 * events are the ones the handles and the cards listen for, and do not
 * bubble: only the editor hears them.
 */
function releaseEditorHover(container: HTMLElement): void {
  for (const editor of container.querySelectorAll('.ProseMirror')) {
    editor.dispatchEvent(new PointerEvent('pointerout'))
    editor.dispatchEvent(new PointerEvent('pointerover'))
    editor.dispatchEvent(new MouseEvent('mouseout'))
  }
}

/**
 * Takes the pointer off the editors under `container` when they leave the
 * screen. A note hidden with its handles or link card open (a link followed,
 * ⌘K, Back) keeps them open, their positioning watches the hidden note from
 * then on, and each read of it lays out a note nobody sees. The release runs
 * in the commit that hides the note, before anything can measure it.
 */
export function useEditorHoverRelease(
  container: RefObject<HTMLElement | null>,
  hidden: boolean,
): void {
  useLayoutEffect(() => {
    if (hidden && container.current !== null) {
      releaseEditorHover(container.current)
    }
  }, [container, hidden])
}
