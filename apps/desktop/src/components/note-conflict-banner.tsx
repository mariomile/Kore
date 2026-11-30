import type { ReactElement } from 'react'
import { InlineAlert } from '@/components/inline-alert'
import { Button } from '@/components/ui/button'

interface NoteConflictBannerProps {
  /** Keep the editor's version (it has been saving all along). */
  onKeepMine: () => void
  /** Load the other side's version (discards the buffer). */
  onLoadTheirs: () => void
  /** Keep both versions of the clashing lines, mine first. */
  onKeepBoth: () => void
}

/**
 * The non-destructive conflict prompt (Plan 05): the same lines changed here
 * and elsewhere. Edits on separate lines merge without asking, so this only
 * shows for a real clash. Typing keeps saving while it shows; the other
 * version waits until the user picks. The actions map 1:1 onto the note
 * session's `keepMine`/`loadTheirs`/`keepBoth`.
 */
export function NoteConflictBanner({
  onKeepMine,
  onLoadTheirs,
  onKeepBoth,
}: NoteConflictBannerProps): ReactElement {
  return (
    <InlineAlert className="mb-4 flex flex-wrap items-center gap-x-3 gap-y-2">
      <span className="min-w-0 flex-1">
        The same lines changed on another device. Yours is saved; pick what to keep.
      </span>
      <div className="flex gap-2">
        <Button size="xs" variant="outline" onClick={onKeepMine}>
          Keep mine
        </Button>
        <Button size="xs" variant="outline" onClick={onLoadTheirs}>
          Load theirs
        </Button>
        <Button size="xs" variant="outline" onClick={onKeepBoth}>
          Keep both
        </Button>
      </div>
    </InlineAlert>
  )
}
