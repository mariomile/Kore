import type { ReactElement } from 'react'
import { foldTag, type NoteListFilter } from '@kore/core'
import { Circle, Note } from '@/components/icons'
import { TagIcon } from '@/components/tags/tag-icon'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'
import { useTagIcons } from '@/hooks/use-tag-icons'
import { useTypeShelves } from '@/hooks/use-type-shelves'
import { cn } from '@/lib/utils'
import { HEADER_SELECT_TRIGGER_CLASS } from './all-notes-view-controls'

/** Select values: Base UI keys its items by string; a type is its folded key. */
const ALL = 'all'
const NO_TYPE = 'no-type'
const TYPE_PREFIX = 'type:'

interface TypeFilterMenuProps {
  filter: NoteListFilter
  /** Notes that carry no type (the old Inbox), or undefined while loading. */
  noTypeCount: number | undefined
  onSelect: (filter: NoteListFilter) => void
}

/**
 * The Notes page's Type pill, beside File type: every note, the notes with no
 * type yet, or one type's notes. It replaces the Inbox/All/#tag chip row
 * (Mario, 2026-12-08: "Inbox" read as a folder; "No type" says what it is).
 */
export function TypeFilterMenu({
  filter,
  noTypeCount,
  onSelect,
}: TypeFilterMenuProps): ReactElement {
  const { types } = useTypeShelves()
  const icons = useTagIcons()
  const value =
    filter.kind === 'inbox'
      ? NO_TYPE
      : filter.kind === 'all' && filter.tag != null
        ? `${TYPE_PREFIX}${foldTag(filter.tag)}`
        : ALL
  const labels: Record<string, string> = {
    [ALL]: 'Type',
    [NO_TYPE]: 'No type',
    ...Object.fromEntries(types.map((type) => [`${TYPE_PREFIX}${type.key}`, type.name])),
  }
  // A tag reached from a link that is not a configured type still names
  // itself on the pill.
  if (filter.kind === 'all' && filter.tag != null && labels[value] === undefined) {
    labels[value] = `#${filter.tag}`
  }
  return (
    <Select
      value={value}
      items={labels}
      onValueChange={(next) => {
        if (next === NO_TYPE) {
          onSelect({ kind: 'inbox' })
        } else if (typeof next === 'string' && next.startsWith(TYPE_PREFIX)) {
          const key = next.slice(TYPE_PREFIX.length)
          const type = types.find((entry) => entry.key === key)
          onSelect({ kind: 'all', tag: type?.tag ?? key })
        } else {
          onSelect({ kind: 'all' })
        }
      }}
    >
      <SelectTrigger
        aria-label="Type"
        size="sm"
        className={cn(HEADER_SELECT_TRIGGER_CLASS, value !== ALL && 'text-text')}
      >
        <SelectValue />
      </SelectTrigger>
      <SelectContent
        alignItemWithTrigger={false}
        align="end"
        sideOffset={6}
        className="max-h-96 w-auto min-w-52 p-1"
      >
        <SelectItem value={ALL} className="text-[13px]">
          <Note aria-hidden className="size-3.5 text-text-muted" />
          <span className="flex-1">All notes</span>
        </SelectItem>
        <SelectItem value={NO_TYPE} className="text-[13px]">
          <Circle aria-hidden className="size-3.5 text-text-muted" />
          <span className="flex-1">No type</span>
          {noTypeCount === undefined ? null : (
            <span className="text-text-muted tabular-nums">{noTypeCount}</span>
          )}
        </SelectItem>
        {types.map((type) => (
          <SelectItem key={type.key} value={`${TYPE_PREFIX}${type.key}`} className="text-[13px]">
            <TagIcon icon={icons.get(type.key)} className="size-3.5 text-text-muted" />
            <span className="flex-1">{type.name}</span>
            <span className="text-text-muted tabular-nums">{type.count}</span>
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}
