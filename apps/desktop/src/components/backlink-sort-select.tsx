import type { ReactElement } from 'react'
import { BACKLINK_SORTS, type BacklinkSort } from '@kore/core'
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from '@/components/ui/select'
import { BACKLINK_SORT_LABELS } from '@/lib/backlink-sort'
import { useSettings } from '@/providers/settings-provider'

function isBacklinkSort(value: unknown): value is BacklinkSort {
  return typeof value === 'string' && (BACKLINK_SORTS as readonly string[]).includes(value)
}

/**
 * The incoming-backlinks section's sort, on the Mac: a small pill at the
 * header's trailing edge naming the current order (the iPhone section's pill
 * in Mac sizes), dropping the persisted `backlinksSort` choices below it.
 */
export function BacklinkSortSelect(): ReactElement {
  const { settings, updateSettings } = useSettings()
  return (
    <Select
      value={settings.backlinksSort}
      items={BACKLINK_SORT_LABELS}
      onValueChange={(value) => {
        if (isBacklinkSort(value)) {
          updateSettings({ backlinksSort: value })
        }
      }}
    >
      <SelectTrigger
        aria-label="Sort backlinks"
        size="sm"
        className="h-6 gap-1 rounded-full border-0 bg-surface-hover py-0 pr-1.5 pl-2.5 text-xs font-medium text-text-secondary hover:text-text data-[size=sm]:h-6 data-[size=sm]:rounded-full dark:bg-surface-hover dark:hover:bg-surface-hover [&_svg]:size-3! [&_svg]:text-text-muted"
      >
        <SelectValue />
      </SelectTrigger>
      <SelectContent align="end" sideOffset={4} className="w-auto min-w-40 p-1">
        {BACKLINK_SORTS.map((sort) => (
          <SelectItem key={sort} value={sort} className="text-[13px]">
            {BACKLINK_SORT_LABELS[sort]}
          </SelectItem>
        ))}
      </SelectContent>
    </Select>
  )
}
