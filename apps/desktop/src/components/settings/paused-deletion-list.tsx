import { useState, type ReactElement } from 'react'
import { ChevronDown } from '@/components/icons'
import { Button } from '@/components/ui/button'

/** Rows shown before "Show all": enough to recognise the set at a glance. */
const PREVIEW = 5

const count = new Intl.NumberFormat()

/** A vault path as the user knows the note: its name, and the folder it lives in. */
function describe(path: string): { name: string; folder: string } {
  const slash = path.lastIndexOf('/')
  const file = path.slice(slash + 1)
  return {
    name: file.replace(/\.md$/i, ''),
    folder: slash === -1 ? '' : path.slice(0, slash),
  }
}

/**
 * The notes a paused mass deletion is about, so the user sees what would go
 * before pressing "Delete them anyway". Shared by the Mac and iPhone Sync
 * pages. Folder paths ellipsize; the full path is the row's tooltip.
 */
export function PausedDeletionList({ paths }: { paths: readonly string[] }): ReactElement | null {
  const [expanded, setExpanded] = useState(false)
  if (paths.length === 0) {
    return null
  }
  const sorted = [...paths].sort((a, b) => a.localeCompare(b))
  const shown = expanded ? sorted : sorted.slice(0, PREVIEW)
  const hidden = sorted.length - shown.length
  return (
    <div className="flex flex-col gap-1">
      <ul
        aria-label="Notes that would be deleted"
        className="flex max-h-72 flex-col overflow-y-auto rounded-xl bg-surface-hover p-1"
      >
        {shown.map((path) => {
          const { name, folder } = describe(path)
          return (
            <li
              key={path}
              title={path}
              className="flex min-w-0 items-baseline gap-2 rounded-lg px-2.5 py-1.5"
            >
              <span className="min-w-0 shrink truncate text-sm text-text">{name}</span>
              {folder !== '' ? (
                <span className="min-w-0 flex-1 truncate text-xs text-text-muted">{folder}</span>
              ) : null}
            </li>
          )
        })}
      </ul>
      {hidden > 0 ? (
        <div className="-ml-2">
          <Button size="xs" variant="ghost" onClick={() => setExpanded(true)}>
            <ChevronDown data-icon="inline-start" />
            Show all {count.format(sorted.length)}
          </Button>
        </div>
      ) : null}
    </div>
  )
}
