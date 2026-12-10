import { NodeSelection } from '@prosekit/pm/state'
import type { EditorView } from '@prosekit/pm/view'
import { createValueStore } from '@/lib/value-store'
import type { MoveDestination } from './move-branch'

type MoveTo = (destination: MoveDestination) => Promise<boolean>

/**
 * A block picked up by its grip and carried out of its note: while the drag
 * lasts, the places outside the editor that take it (a day in the sidebar or
 * the Details calendar) read it here, mark the target under the pointer, and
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
  document.addEventListener('dragstart', start)
  document.addEventListener('dragend', end)
  return () => {
    document.removeEventListener('dragstart', start)
    document.removeEventListener('dragend', end)
    end()
  }
}
