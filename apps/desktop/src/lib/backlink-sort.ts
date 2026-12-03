import type { BacklinkSortField } from '@kore/core'

/** The sort rows of the section's menu, in menu order, labelled the same on Mac and iPhone. */
export const BACKLINK_SORT_FIELDS: readonly { field: BacklinkSortField; label: string }[] = [
  { field: 'title', label: 'Sort alphabetically' },
  { field: 'date', label: 'Sort by date' },
  { field: 'mentions', label: 'Sort by number of mentions' },
]

/** The muted "N mentions" beside a source title, or `null` for a single mention. */
export function mentionCountLabel(count: number): string | null {
  return count > 1 ? `${count} mentions` : null
}
