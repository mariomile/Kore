import type { BacklinkSort } from '@kore/core'

/** What the incoming backlinks can be sorted by; each field has two directions. */
export type BacklinkSortField = 'title' | 'date' | 'mentions'

/** The sort rows of the section's menu, in menu order, labelled the same on Mac and iPhone. */
export const BACKLINK_SORT_FIELDS: readonly { field: BacklinkSortField; label: string }[] = [
  { field: 'title', label: 'Sort alphabetically' },
  { field: 'date', label: 'Sort by date' },
  { field: 'mentions', label: 'Sort by number of mentions' },
]

/** Each field's first direction when picked: A to Z, newest, most mentioned. */
const NATURAL_SORT: Record<BacklinkSortField, BacklinkSort> = {
  title: 'title-asc',
  date: 'date-desc',
  mentions: 'mentions-desc',
}

const REVERSED_SORT: Record<BacklinkSort, BacklinkSort> = {
  'title-asc': 'title-desc',
  'title-desc': 'title-asc',
  'date-desc': 'date-asc',
  'date-asc': 'date-desc',
  'mentions-desc': 'mentions-asc',
  'mentions-asc': 'mentions-desc',
}

const SORT_PARTS: Record<BacklinkSort, { field: BacklinkSortField; ascending: boolean }> = {
  'title-asc': { field: 'title', ascending: true },
  'title-desc': { field: 'title', ascending: false },
  'date-desc': { field: 'date', ascending: false },
  'date-asc': { field: 'date', ascending: true },
  'mentions-desc': { field: 'mentions', ascending: false },
  'mentions-asc': { field: 'mentions', ascending: true },
}

/** A sort's field and whether it runs ascending (the menu's arrow points up). */
export function backlinkSortParts(sort: BacklinkSort): {
  field: BacklinkSortField
  ascending: boolean
} {
  return SORT_PARTS[sort]
}

/**
 * The sort after picking `field` in the menu: the current field flips its
 * direction, another field starts in its natural one.
 */
export function pickBacklinkSort(current: BacklinkSort, field: BacklinkSortField): BacklinkSort {
  return backlinkSortParts(current).field === field ? REVERSED_SORT[current] : NATURAL_SORT[field]
}

/** The muted "N mentions" beside a source title, or `null` for a single mention. */
export function mentionCountLabel(count: number): string | null {
  return count > 1 ? `${count} mentions` : null
}
