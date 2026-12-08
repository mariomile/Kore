import type { ReactElement } from 'react'
import {
  FILE_KIND_FILTERS,
  foldTag,
  tagDisplayName,
  type FileKindFilter,
  type NoteListFilter,
} from '@kore/core'
import {
  Circle,
  Globe,
  Image,
  Layers,
  LayoutGrid,
  Note,
  Notebook,
  Paperclip,
  Play,
  type Icon,
} from '@/components/icons'
import { TagIcon } from '@/components/tags/tag-icon'
import {
  Select,
  SelectContent,
  SelectGroup,
  SelectItem,
  SelectLabel,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'
import { useTagIcons } from '@/hooks/use-tag-icons'
import { useTypeShelves } from '@/hooks/use-type-shelves'
import { cn } from '@/lib/utils'
import { HEADER_SELECT_TRIGGER_CLASS } from './all-notes-view-controls'

/** What the Notes page lists: which notes (all, untyped, one type) or one kind of loose file. */
export interface NotesShown {
  filter: NoteListFilter
  fileKind: FileKindFilter | null
}

/** Select values: Base UI keys its items by string. */
const EVERYTHING = 'everything'
const NOTES_ONLY = 'notes'
const NO_TYPE = 'no-type'
const TYPE_PREFIX = 'type:'
const FILE_PREFIX = 'file:'

type FileKind = Exclude<FileKindFilter, 'notes'>

const FILE_KINDS = FILE_KIND_FILTERS.filter(
  (entry): entry is { readonly kind: FileKind; readonly label: string } => entry.kind !== 'notes',
)

const FILE_GLYPHS: Readonly<Record<FileKind, Icon>> = {
  pdf: Notebook,
  image: Image,
  html: Globe,
  media: Play,
  views: LayoutGrid,
  other: Paperclip,
}

/** The Select value naming what is shown now. */
function shownValue({ filter, fileKind }: NotesShown): string {
  if (fileKind !== null && fileKind !== 'notes') {
    return `${FILE_PREFIX}${fileKind}`
  }
  if (filter.kind === 'inbox') {
    return NO_TYPE
  }
  if (filter.kind === 'all' && filter.tag != null) {
    return `${TYPE_PREFIX}${foldTag(filter.tag)}`
  }
  return fileKind === 'notes' ? NOTES_ONLY : EVERYTHING
}

interface ShowMenuProps {
  shown: NotesShown
  /** Notes that carry no type, or undefined while loading. */
  noTypeCount: number | undefined
  onShow: (next: NotesShown) => void
}

/**
 * The Notes page's one Show pill: everything, notes only, the notes with no
 * type, one type's notes, or one kind of the vault's loose files. One choice,
 * one list: it replaced the Inbox/#tag chips and the separate File type pill,
 * which could contradict each other (Mario, 2026-12-08).
 */
export function ShowMenu({ shown, noTypeCount, onShow }: ShowMenuProps): ReactElement {
  const { types } = useTypeShelves()
  const icons = useTagIcons()
  const value = shownValue(shown)
  const labels: Record<string, string> = {
    [EVERYTHING]: 'Show',
    [NOTES_ONLY]: 'Notes',
    [NO_TYPE]: 'No type',
    ...Object.fromEntries(
      types.map((type) => [`${TYPE_PREFIX}${type.key}`, tagDisplayName(type.name)]),
    ),
    ...Object.fromEntries(FILE_KINDS.map(({ kind, label }) => [`${FILE_PREFIX}${kind}`, label])),
  }
  // A tag reached from a link that is not a configured type still names
  // itself on the pill.
  if (shown.filter.kind === 'all' && shown.filter.tag != null && labels[value] === undefined) {
    labels[value] = tagDisplayName(shown.filter.tag)
  }
  const pick = (next: unknown): void => {
    if (typeof next !== 'string') {
      return
    }
    if (next.startsWith(FILE_PREFIX)) {
      const kind = FILE_KINDS.find((entry) => `${FILE_PREFIX}${entry.kind}` === next)?.kind
      onShow({ filter: { kind: 'all' }, fileKind: kind ?? null })
    } else if (next.startsWith(TYPE_PREFIX)) {
      const key = next.slice(TYPE_PREFIX.length)
      const tag = types.find((entry) => entry.key === key)?.tag ?? key
      onShow({ filter: { kind: 'all', tag }, fileKind: null })
    } else if (next === NO_TYPE) {
      onShow({ filter: { kind: 'inbox' }, fileKind: null })
    } else {
      onShow({ filter: { kind: 'all' }, fileKind: next === NOTES_ONLY ? 'notes' : null })
    }
  }
  const item = 'text-[13px]'
  const glyph = 'size-3.5 text-text-muted'
  const count = 'text-text-muted tabular-nums'
  return (
    <Select value={value} items={labels} onValueChange={pick}>
      <SelectTrigger
        aria-label="Show"
        size="sm"
        className={cn(HEADER_SELECT_TRIGGER_CLASS, value !== EVERYTHING && 'text-text')}
      >
        <SelectValue />
      </SelectTrigger>
      <SelectContent
        alignItemWithTrigger={false}
        align="end"
        sideOffset={6}
        className="max-h-[28rem] w-auto min-w-56 p-1"
      >
        <SelectGroup className="p-0">
          <SelectItem value={EVERYTHING} className={item}>
            <Layers aria-hidden className={glyph} />
            <span className="flex-1">Everything</span>
          </SelectItem>
          <SelectItem value={NOTES_ONLY} className={item}>
            <Note aria-hidden className={glyph} />
            <span className="flex-1">Notes</span>
          </SelectItem>
          <SelectItem value={NO_TYPE} className={item}>
            <Circle aria-hidden className={glyph} />
            <span className="flex-1">No type</span>
            {noTypeCount === undefined ? null : <span className={count}>{noTypeCount}</span>}
          </SelectItem>
        </SelectGroup>
        {types.length > 0 ? (
          <SelectGroup className="p-0 pt-2">
            <SelectLabel className="px-2 text-2xs font-medium text-text-muted">Types</SelectLabel>
            {types.map((type) => (
              <SelectItem key={type.key} value={`${TYPE_PREFIX}${type.key}`} className={item}>
                <TagIcon icon={icons.get(type.key)} className={glyph} />
                <span className="flex-1">{tagDisplayName(type.name)}</span>
                <span className={count}>{type.count}</span>
              </SelectItem>
            ))}
          </SelectGroup>
        ) : null}
        <SelectGroup className="p-0 pt-2">
          <SelectLabel className="px-2 text-2xs font-medium text-text-muted">Files</SelectLabel>
          {FILE_KINDS.map(({ kind, label }) => {
            const Glyph = FILE_GLYPHS[kind]
            return (
              <SelectItem key={kind} value={`${FILE_PREFIX}${kind}`} className={item}>
                <Glyph aria-hidden className={glyph} />
                <span className="flex-1">{label}</span>
              </SelectItem>
            )
          })}
        </SelectGroup>
      </SelectContent>
    </Select>
  )
}
