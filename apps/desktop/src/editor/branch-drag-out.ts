import { NodeSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { haptic } from '@/lib/haptics'
import { createValueStore } from '@/lib/value-store'
import type { MoveDestination } from './move-branch'

type MoveTo = (destination: MoveDestination) => Promise<boolean>

/**
 * A block picked up by its grip (or held and dragged by touch) and carried
 * out of its note: while the drag lasts, the places outside the editor that
 * take it (a day in the sidebar, the Details calendar, the iPhone's week
 * strip) read it here, mark the target under the pointer, and
 * hand `move` a destination on drop. The move is `moveBranch`, the same one
 * "Move to note…" runs.
 */
export interface BranchDragOut {
  readonly move: MoveTo
  /** The drop target under the pointer, by its own key (a day's ISO date). */
  readonly over: string | null
}

export const branchDragOut = createValueStore<BranchDragOut | null>(null)

/** Marks the target under the pointer of the drag in progress, if any. */
export function hoverBranchDragOut(over: string | null): void {
  const drag = branchDragOut.get()
  if (drag !== null && drag.over !== over) {
    branchDragOut.set({ ...drag, over })
  }
}

/** How each tracked editor moves the block at `pos` (see {@link trackBranchDragOut}). */
const moveFromByView = new WeakMap<EditorView, (pos: number) => MoveTo | null>()

/** The attribute naming a drop target to a touch drag: its key (a day's ISO date). */
export const DROP_TARGET_ATTRIBUTE = 'data-branch-drop'
const DROP_TARGET_SELECTOR = '[data-branch-drop]'

/** A block carried by touch, which iOS sends no drag events for. */
export interface TouchBranchDragOut {
  /** The finger moved: marks the drop target under it, true when there is one. */
  readonly at: (x: number, y: number) => boolean
  /** Let go: true when it landed on a target, whose move is now under way. */
  readonly drop: () => boolean
  readonly cancel: () => void
}

/**
 * Publishes the block at `pos` of a tracked `view`, held and dragged by
 * touch, the way a grip drag is published; the finger finds targets by
 * {@link DROP_TARGET_ATTRIBUTE}. Null when the block can't move.
 */
export function liftBranchByTouch(
  view: EditorView,
  pos: number,
  destinationFor: (key: string) => MoveDestination,
): TouchBranchDragOut | null {
  const move = moveFromByView.get(view)?.(pos) ?? null
  if (move === null) {
    return null
  }
  branchDragOut.set({ move, over: null })
  const cancel = (): void => {
    if (branchDragOut.get()?.move === move) {
      branchDragOut.set(null)
    }
  }
  return {
    at: (x, y) => {
      const target = document
        .elementFromPoint(x, y)
        ?.closest(DROP_TARGET_SELECTOR)
        ?.getAttribute(DROP_TARGET_ATTRIBUTE)
      const over = target ?? null
      if (over !== null && branchDragOut.get()?.over !== over) {
        haptic('snap')
      }
      hoverBranchDragOut(over)
      return over !== null
    },
    drop: () => {
      const over = branchDragOut.get()?.over ?? null
      cancel()
      if (over === null) {
        return false
      }
      haptic('drop')
      void move(destinationFor(over))
      return true
    },
    cancel,
  }
}

/**
 * Publishes a block of `view` lifted by its grip for as long as the drag
 * lasts. The grip selects its block on pointerdown and sets `view.dragging`
 * in its own dragstart, before that bubbles to the document. `moveFrom`
 * returns how to move the block at `pos`, or null when it can't move.
 * Returns the cleanup.
 */
export function trackBranchDragOut(
  view: EditorView,
  moveFrom: (pos: number) => MoveTo | null,
): () => void {
  let started: MoveTo | null = null
  const end = (): void => {
    if (started !== null && branchDragOut.get()?.move === started) {
      branchDragOut.set(null)
    }
    started = null
  }
  const start = (): void => {
    const picked = view.state.selection
    if (view.dragging === null || !(picked instanceof NodeSelection)) {
      return
    }
    started = moveFrom(picked.from)
    if (started !== null) {
      branchDragOut.set({ move: started, over: null })
    }
  }
  moveFromByView.set(view, moveFrom)
  document.addEventListener('dragstart', start)
  document.addEventListener('dragend', end)
  return () => {
    moveFromByView.delete(view)
    document.removeEventListener('dragstart', start)
    document.removeEventListener('dragend', end)
    end()
  }
}
