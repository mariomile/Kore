import type { ReactElement } from 'react'
import {
  displayNoteTitle,
  foldCrumbs,
  listNoteTypeBadges,
  noteFolderCrumbs,
  tagDisplayName,
  type DateFormat,
  type NoteTypeBadge,
  type WikiSuggestion,
} from '@kore/core'
import { CalendarDays, Globe, Note, Plus, User } from '@/components/icons'
import { TagIcon } from '@/components/tags/tag-icon'
import { formatDayLabel } from '@/lib/dates'
import { cn } from '@/lib/utils'

/** What a note-picker row stands for, which picks its glyph. */
export type NotePickerRowKind = 'note' | 'daily' | 'create' | 'contact' | 'url'

/**
 * The type badges of the suggestions' notes, in one query. A failed lookup
 * leaves rows without a type rather than the picker without rows.
 */
export async function suggestionTypeBadges(
  suggestions: readonly WikiSuggestion[],
): Promise<ReadonlyMap<string, NoteTypeBadge>> {
  const paths = suggestions.flatMap((suggestion) =>
    suggestion.path === null ? [] : [suggestion.path],
  )
  return await listNoteTypeBadges(paths).catch((error: unknown) => {
    console.error('note type badges failed:', error)
    return new Map<string, NoteTypeBadge>()
  })
}

/**
 * The second line of a note-picker row (the `[[`/`@` menu and the Link
 * picker): what kind of note it is and where it lives, `Person · CRM › People`.
 * Two notes with one name read apart at a glance. Undefined for a root note
 * with no type, which keeps its one-line row.
 */
export function notePickerDetail(
  path: string | null,
  badge: NoteTypeBadge | undefined,
): string | undefined {
  const parts: string[] = []
  if (badge !== undefined) {
    parts.push(tagDisplayName(badge.tag.slice(badge.tag.lastIndexOf('/') + 1)))
  }
  if (path !== null) {
    const crumbs = foldCrumbs(noteFolderCrumbs(path), 3)
    if (crumbs.length > 0) {
      parts.push(crumbs.map((crumb) => crumb?.name ?? '…').join(' › '))
    }
  }
  return parts.length > 0 ? parts.join(' · ') : undefined
}

/** How one suggested note reads in a picker: glyph, title line, detail line. */
export interface NotePickerRow {
  readonly kind: NotePickerRowKind
  readonly label: string
  readonly detail: string | undefined
  readonly badge: NoteTypeBadge | undefined
}

/**
 * One suggestion as a picker row, shared by the `[[`/`@` menu and the Link
 * picker. A generated date leads with its phrase ("Next Friday") and a daily
 * with its formatted day; a note reads as its rendered title, with the alias
 * that matched (if any), its type and its folder underneath.
 */
export function notePickerRow(
  suggestion: WikiSuggestion,
  badges: ReadonlyMap<string, NoteTypeBadge>,
  dateFormat: DateFormat,
): NotePickerRow {
  const { title, alias, date, path, generated } = suggestion
  if (date !== null) {
    return generated !== undefined
      ? {
          kind: 'daily',
          label: generated.phrase,
          detail: formatDayLabel(date, dateFormat),
          badge: undefined,
        }
      : {
          kind: 'daily',
          label: formatDayLabel(date, dateFormat),
          detail: path === null ? `${date} · new` : date,
          badge: undefined,
        }
  }
  const badge = path === null ? undefined : badges.get(path)
  const detail = [alias !== null ? `“${alias}”` : undefined, notePickerDetail(path, badge)]
    .filter((part) => part !== undefined)
    .join(' · ')
  return {
    kind: 'note',
    label: displayNoteTitle(title),
    detail: detail === '' ? undefined : detail,
    badge,
  }
}

/**
 * A note-picker row's leading glyph: the note's type icon when its type has
 * one, else the glyph of what the row is (a note, a day, a contact, a new
 * note, a web link). Muted, like every list glyph in Kore.
 */
export function NotePickerIcon({
  kind,
  badge,
  className,
}: {
  kind: NotePickerRowKind
  badge?: NoteTypeBadge | undefined
  className?: string
}): ReactElement {
  const glyph = cn('size-4 text-text-muted', className)
  if (kind === 'note' && badge?.icon !== undefined) {
    return <TagIcon icon={badge.icon} className={glyph} emojiClassName="text-sm" />
  }
  const Glyph = { note: Note, daily: CalendarDays, create: Plus, contact: User, url: Globe }[kind]
  return <Glyph aria-hidden className={glyph} />
}
