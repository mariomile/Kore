import type { ReactElement } from 'react'
import { displayNoteTitle, type NoteListEntry } from '@kore/core'
import { formatRecencyLabel } from '@/lib/dates'
import { useSettings } from '@/providers/settings-provider'
import { SidebarSection } from './sidebar-section'
import { useRailPeek } from './use-rail-peek'

/** Rows the section lists; the folder page itself holds the rest. */
const LIMIT = 5

/**
 * A folder's latest notes, newest first, so the Details answer "what moved
 * here lately" without scanning the table. A click reads the note in a peek
 * beside the rail and ⌘-click opens it, like Similar notes. Renders nothing for
 * an empty folder.
 */
export function RecentNotesSection({
  notes,
}: {
  notes: readonly NoteListEntry[]
}): ReactElement | null {
  const { settings } = useSettings()
  const { open, peek } = useRailPeek()
  if (notes.length === 0) {
    return null
  }
  const recent = notes.toSorted((a, b) => b.mtime - a.mtime).slice(0, LIMIT)

  return (
    <SidebarSection storageKey="folderRecent" title="Recently edited">
      <ul className="space-y-1">
        {recent.map((note) => (
          <li key={note.path}>
            <button
              type="button"
              onClick={(event) => open(note.path, event)}
              className="flex w-full items-baseline gap-2 rounded-md px-3 py-1 text-left leading-5 text-text-secondary transition-colors duration-100 hover:bg-surface-hover hover:text-text"
            >
              <span className="min-w-0 flex-1 truncate text-xs font-medium">
                {displayNoteTitle(note.title)}
              </span>
              <span className="shrink-0 text-xs text-text-muted tabular-nums">
                {formatRecencyLabel(note.mtime, settings)}
              </span>
            </button>
          </li>
        ))}
      </ul>
      {peek}
    </SidebarSection>
  )
}
