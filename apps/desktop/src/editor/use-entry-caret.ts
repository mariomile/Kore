import { useLayoutEffect, useMemo, useRef } from 'react'
import type { CaretSelection } from '@/editor/arrival-caret'
import type { NoteEditorHandle } from '@/editor/note-editor'
import { useRouter } from '@/routing/router'

/** A note page's caret memory on the history entry it shows. */
export interface EntryCaret {
  /** The caret `path` left on this entry, when Back or Forward returned here. */
  saved(path: string): CaretSelection | null
  /** Remember `handle`'s caret for `path` on this entry (as the page unmounts). */
  save(path: string, handle: NoteEditorHandle): void
}

const DISABLED: EntryCaret = { saved: () => null, save: () => {} }

/**
 * Remember where a note page's caret was on each history entry, so Back to
 * that entry puts it back. Off (`enabled` false) for surfaces that are not one
 * page per entry: the daily stream mounts and unmounts many days on one entry.
 */
export function useEntryCaret(enabled: boolean): EntryCaret {
  const { entryId, saveCaret, savedCaret } = useRouter()
  // The entry this page last showed. A page saves as it unmounts, when the
  // router has already moved to the next entry, so it reads this, not the
  // router's current entry.
  const entryRef = useRef(entryId)
  useLayoutEffect(() => {
    entryRef.current = entryId
  }, [entryId])
  return useMemo<EntryCaret>(() => {
    if (!enabled) {
      return DISABLED
    }
    return {
      saved: (path) => {
        const caret = savedCaret(entryRef.current)
        return caret?.path === path ? caret.selection : null
      },
      save: (path, handle) => {
        const selection = handle.getSelection?.()
        if (selection !== undefined) {
          saveCaret(entryRef.current, { path, selection })
        }
      },
    }
  }, [enabled, saveCaret, savedCaret])
}
