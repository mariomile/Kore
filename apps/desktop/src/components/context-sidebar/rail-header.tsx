import type { ReactElement, ReactNode } from 'react'
import { displayNoteTitle, noteFileStem } from '@kore/core'
import { CalendarDays, Folder, Note, type Icon } from '@/components/icons'
import { formatRecencyLabel } from '@/lib/dates'
import { useNoteSource } from '@/lib/notes/use-note-source'
import { useNoteTypedProperties } from '@/lib/tags/use-note-typed-properties'
import { useSettings } from '@/providers/settings-provider'

/**
 * The top of the Details card: which page the rail is describing, so a glance
 * tells it apart from the note beside it. Icon tile, the page's name, one
 * quiet line under it.
 */
export function RailHeader({
  icon: Glyph,
  leading,
  title,
  subtitle,
  children,
}: {
  icon: Icon
  /** Takes the icon tile's place (the ask panel's back button). */
  leading?: ReactNode
  title: string
  subtitle: string | null
  /** A trailing control (the ask panel's "Open in Chat"). */
  children?: ReactNode
}): ReactElement {
  return (
    <header className="flex flex-none items-center gap-2.5 px-4 pt-3.5 pb-1.5 group-data-[corner-toggle]/rail:pr-12">
      {leading ?? (
        <span
          aria-hidden
          className="flex size-8 shrink-0 items-center justify-center rounded-lg bg-surface-hover text-text-secondary"
        >
          <Glyph className="size-4" />
        </span>
      )}
      <span className="flex min-w-0 flex-1 flex-col">
        <span className="truncate text-sm font-semibold leading-5 text-text">{title}</span>
        {subtitle === null ? null : (
          <span className="truncate text-xs leading-4 text-text-muted">{subtitle}</span>
        )}
      </span>
      {children}
    </header>
  )
}

/** A note's header: its title, its type and when it last changed. */
export function NoteRailHeader({ path }: { path: string }): ReactElement {
  const { row } = useNoteSource(path)
  const { tags } = useNoteTypedProperties(path)
  const { settings } = useSettings()
  const type =
    tags
      .find((entry) => entry.type !== null)
      ?.tag.split('/')
      .at(-1) ?? null
  const edited = row ? editedLabel(formatRecencyLabel(row.mtime, settings), row.mtime) : null
  const subtitle = [type, edited].filter((part) => part !== null).join(' · ')
  return (
    <RailHeader
      icon={Note}
      title={displayNoteTitle(row?.title ?? noteFileStem(path))}
      subtitle={subtitle === '' ? null : subtitle}
    />
  )
}

/** "edited at 14:20", "edited yesterday", "edited Mon", "edited Dec 3". */
function editedLabel(recency: string, epochMs: number): string {
  if (new Date(epochMs).toDateString() === new Date().toDateString()) {
    return `edited at ${recency}`
  }
  return `edited ${recency === 'Yesterday' ? 'yesterday' : recency}`
}

/** A day's header. */
export function DailyRailHeader({ title }: { title: string }): ReactElement {
  return <RailHeader icon={CalendarDays} title={title} subtitle="Daily note" />
}

/** A folder's header: its name and where it sits. */
export function FolderRailHeader({
  path,
  subtitle,
}: {
  path: string
  subtitle: string | null
}): ReactElement {
  return <RailHeader icon={Folder} title={path.split('/').at(-1) ?? path} subtitle={subtitle} />
}
