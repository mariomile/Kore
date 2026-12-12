import { useCallback, useEffect, useLayoutEffect, useMemo, useRef } from 'react'
import { definePlugin, type Editor } from '@prosekit/core'
import { useEditor, useExtension } from '@meowdown/react'
import { Plugin } from '@prosekit/pm/state'
import { noteArrived } from '@/lib/responsiveness-log'

const PANE = 'data-note-pane'
const ARRIVING = 'data-note-arriving'

/**
 * The longest document that is held back, in document positions (about one
 * per character). The second drawing takes as long as the first, so the wait
 * grows with the note: about a frame on a note of a few pages, most of a
 * second on a book of highlights. Past this size the body shows as soon as it
 * is drawn, and its name follows.
 */
const LONGEST_HELD_BACK = 20_000

/**
 * Spread on the element a note is drawn in, title, fields and backlinks
 * included: the {@link NoteArrival} in its editor holds all of it back.
 */
export const arrivesWhole = { [PANE]: '' } as const

/** Is a note under `container` still held back by its {@link NoteArrival}? */
export function hasArrivingNote(container: ParentNode): boolean {
  return container.querySelector(`[${CSS.escape(ARRIVING)}]`) !== null
}

/**
 * The element `editor`'s note arrives in, when it is mounted in one. Kept
 * out of the component: the React Compiler reads the property chains an
 * effect uses while the component renders, and `editor.view` throws before
 * the mount.
 */
function paneOf(editor: Editor): Element | null {
  return editor.mounted ? editor.view.dom.closest(`[${CSS.escape(PANE)}]`) : null
}

/** Whether `editor`'s note is short enough to wait for whole. */
function isHeldBack(editor: Editor): boolean {
  return editor.state.doc.content.size <= LONGEST_HELD_BACK
}

/**
 * Shows a note once its editor is whole. Mounted as a `NoteEditor` child,
 * under an element that carries {@link arrivesWhole}.
 *
 * An editor draws its document twice as it mounts: when its view is made,
 * and again a task later, when the extensions its children queued (node
 * views, the note's name as its title, cards, folds) are added in one batch.
 * A frame painted in between shows the body alone, and the next one moves it
 * down under the title. So the note stays unseen (`index.css`) from the
 * commit that mounts its editor until that batch is drawn, and arrives in
 * one piece: the moment the responsiveness log times a note's opening to.
 * A note longer than {@link LONGEST_HELD_BACK} is not held back, only timed.
 */
export function NoteArrival(): null {
  const editor = useEditor()
  const arriving = useRef<Element | null>(null)
  /** The pane's note is whole, or gone: stop holding it back, and say which pane it was. */
  const release = useCallback((): Element | null => {
    const pane = arriving.current
    arriving.current = null
    pane?.removeAttribute(ARRIVING)
    return pane
  }, [])
  const show = useCallback(() => {
    const pane = release()
    if (pane !== null) {
      noteArrived(pane)
    }
  }, [release])
  useLayoutEffect(() => {
    arriving.current = paneOf(editor)
    if (isHeldBack(editor)) {
      arriving.current?.setAttribute(ARRIVING, '')
    }
    // An editor that leaves before it is whole has not arrived.
    return () => {
      release()
    }
  }, [editor, release])
  useExtension(
    useMemo(
      () =>
        definePlugin(
          new Plugin({
            // A plugin's view is made once the editor has drawn the batch
            // that added the plugin, in the same task: no frame comes between.
            view: () => {
              show()
              return {}
            },
          }),
        ),
      [show],
    ),
  )
  // Whatever becomes of that batch, a note is never left unseen.
  useEffect(() => {
    const late = setTimeout(show)
    return () => clearTimeout(late)
  }, [show])
  return null
}
