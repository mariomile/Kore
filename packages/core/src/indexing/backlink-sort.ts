import type { BacklinkSort } from '../settings/schema-collections'

/** What the incoming backlinks can be sorted by. */
export type BacklinkSortField = 'date' | 'title' | 'mentions'

export type BacklinkSortDirection = 'asc' | 'desc'

/** Split a persisted backlinks sort into its field and direction. */
export function backlinkSortParts(sort: BacklinkSort): {
  field: BacklinkSortField
  direction: BacklinkSortDirection
} {
  const [field, direction] = sort.split('-') as [BacklinkSortField, BacklinkSortDirection]
  return { field, direction }
}

/**
 * Each field's natural first direction: newest first, A to Z, most mentioned
 * first. Picking another field resets to it, as Craft does.
 */
const DEFAULT_DIRECTION: Record<BacklinkSortField, BacklinkSortDirection> = {
  date: 'desc',
  title: 'asc',
  mentions: 'desc',
}

/**
 * The sort after the user picks `field`: the active field flips its
 * direction, another field starts in its natural one.
 */
export function pickBacklinkSort(current: BacklinkSort, field: BacklinkSortField): BacklinkSort {
  const active = backlinkSortParts(current)
  const direction =
    active.field !== field ? DEFAULT_DIRECTION[field] : active.direction === 'asc' ? 'desc' : 'asc'
  return `${field}-${direction}`
}
