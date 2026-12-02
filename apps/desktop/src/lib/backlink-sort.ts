import type { BacklinkSort } from '@kore/core'

/** The incoming-backlinks sort choices, labelled the same on Mac and iPhone. */
export const BACKLINK_SORT_LABELS: Readonly<Record<BacklinkSort, string>> = {
  recent: 'Recent',
  oldest: 'Oldest',
  title: 'Title',
  mentions: 'Most mentions',
}

/** The muted "N mentions" beside a source title, or `null` for a single mention. */
export function mentionCountLabel(count: number): string | null {
  return count > 1 ? `${count} mentions` : null
}
