import { useState, type ReactElement } from 'react'
import {
  errorMessage,
  noteFileStem,
  versionWriterLabel,
  type CloudKeptVersion,
  type VersionWriter,
} from '@kore/core'
import { Note, Restart, Trash } from '@/components/icons'
import { EmptyState } from '@/components/ui/empty-state'
import { Spinner } from '@/components/ui/spinner'
import { useCloudRestore, useCloudTrash, useWriterOf } from '@/lib/cloud/cloud-versions'
import { formatRecencyLabel } from '@/lib/dates'
import { cn } from '@/lib/utils'
import { routeForPath } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { useSettings } from '@/providers/settings-provider'

/**
 * Recently deleted (Mario, 2026-12-13): the notes deleted on any device that
 * Kore Cloud still keeps, newest first, each with where it lived and who
 * deleted it. Restore brings it back into its folder on every device and
 * opens it. The Mac page and the iPhone screen both list it; `touch` keeps
 * Restore always visible, as a round button sized for the thumb.
 */

/** The sentence that opens the page. */
export const TRASH_PROMISE =
  'Notes deleted on any device stay here for 12 months. Restore brings one back everywhere.'

/** "CRM / Meetings · deleted on iPhone", "Input · deleted by Claude". */
function deletedLine(path: string, deleter: VersionWriter): string {
  const folder = path.includes('/')
    ? path.slice(0, path.lastIndexOf('/')).replaceAll('/', ' / ')
    : null
  const who =
    deleter.kind === 'unknown'
      ? null
      : deleter.kind === 'agent'
        ? `deleted by ${deleter.name}`
        : `deleted on ${versionWriterLabel(deleter).replace(/^This /, 'this ')}`
  return [folder, who].filter((part) => part !== null).join(' · ')
}

export function TrashList({ touch }: { touch: boolean }): ReactElement {
  const { available, notes, pending, failed } = useCloudTrash()
  const writerOf = useWriterOf()
  const { settings } = useSettings()

  if (!available) {
    return (
      <EmptyState
        icon={Trash}
        title="Turn on Kore Cloud to keep deleted notes"
        description="With Kore Cloud on, a note deleted on any device stays here for 12 months."
        className="my-16"
      />
    )
  }
  if (pending) {
    return (
      <div className="flex justify-center py-16">
        <Spinner />
      </div>
    )
  }
  if (notes.length === 0) {
    return (
      <EmptyState
        icon={Trash}
        title={failed ? 'Kore Cloud didn’t answer' : 'Nothing deleted'}
        description={
          failed
            ? 'Deleted notes show up here again once it does.'
            : 'Notes you or your agents delete on any device show up here.'
        }
        className="my-16"
      />
    )
  }
  return (
    <ol className="flex flex-col gap-0.5">
      {notes.map((note) => (
        <TrashRow
          key={note.id}
          note={note}
          line={deletedLine(note.path, writerOf(note.replacedBy, note.replacedByDevice))}
          when={formatRecencyLabel(Date.parse(note.replacedAt), settings)}
          touch={touch}
        />
      ))}
    </ol>
  )
}

function TrashRow({
  note,
  line,
  when,
  touch,
}: {
  note: CloudKeptVersion
  line: string
  when: string
  touch: boolean
}): ReactElement {
  const { restoreDeleted } = useCloudRestore()
  const { navigate } = useRouter()
  const [busy, setBusy] = useState(false)
  const [error, setError] = useState<string | null>(null)

  const restore = async (): Promise<void> => {
    setBusy(true)
    setError(null)
    try {
      navigate(routeForPath(await restoreDeleted(note)))
    } catch (caught: unknown) {
      setError(errorMessage(caught))
      setBusy(false)
    }
  }

  return (
    <li
      className={cn(
        'group flex items-center gap-3 rounded-xl px-3 transition-colors duration-100 hover:bg-surface-hover/60 focus-within:bg-surface-hover/60',
        touch ? 'min-h-16 py-2.5' : 'min-h-14 py-2',
      )}
    >
      <span
        aria-hidden
        className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-surface-hover text-text-secondary"
      >
        <Note className="size-4" />
      </span>
      <span className="flex min-w-0 flex-1 flex-col">
        <span className={cn('truncate font-medium text-text', touch ? 'text-base' : 'text-sm')}>
          {noteFileStem(note.path)}
        </span>
        <span className={cn('truncate text-text-muted', touch ? 'text-sm' : 'text-xs')}>
          {error ?? line}
        </span>
      </span>
      <span className={cn('shrink-0 tabular-nums text-text-muted', touch ? 'text-sm' : 'text-xs')}>
        {when}
      </span>
      <button
        type="button"
        disabled={busy}
        aria-label={`Restore ${noteFileStem(note.path)}`}
        onClick={() => void restore()}
        className={cn(
          'flex shrink-0 items-center justify-center rounded-full font-medium transition-opacity duration-150 ease-swift disabled:opacity-60',
          touch
            ? 'size-11 bg-accent-soft text-accent'
            : 'h-8 gap-1.5 bg-accent-fill px-3.5 text-sm text-text-on-brand opacity-0 hover:opacity-90 group-focus-within:opacity-100 group-hover:opacity-100',
        )}
      >
        <Restart aria-hidden className={touch ? 'size-5' : 'size-4'} />
        {touch ? null : busy ? 'Restoring…' : 'Restore'}
      </button>
    </li>
  )
}
