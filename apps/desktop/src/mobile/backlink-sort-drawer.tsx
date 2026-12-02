import type { ReactElement } from 'react'
import { BACKLINK_SORTS } from '@kore/core'
import { Drawer, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { BACKLINK_SORT_LABELS } from '@/lib/backlink-sort'
import { haptic } from '@/lib/haptics'
import { SettingsGroup, SettingsSelectRow } from '@/mobile/settings-list'
import { useSettings } from '@/providers/settings-provider'

interface BacklinkSortDrawerProps {
  open: boolean
  onOpenChange: (open: boolean) => void
}

/**
 * The incoming-backlinks sort sheet on iPhone — the same persisted
 * `backlinksSort` as the Mac section's pill, as a checked list in the shape
 * of the Notes tab's sort sheet. A pick applies live and closes the sheet:
 * there is no second choice to make.
 */
export function BacklinkSortDrawer({ open, onOpenChange }: BacklinkSortDrawerProps): ReactElement {
  const { settings, updateSettings } = useSettings()
  return (
    <Drawer open={open} onOpenChange={onOpenChange}>
      <DrawerContent aria-label="Sort backlinks">
        <div className="flex h-14 shrink-0 items-end justify-center px-12 pb-1">
          <DrawerTitle className="truncate px-0 pt-0 pb-2.5 text-center text-[17px] font-semibold">
            Sort backlinks
          </DrawerTitle>
        </div>
        <div className="px-4 pt-4 pb-8">
          <SettingsGroup>
            {BACKLINK_SORTS.map((sort) => (
              <SettingsSelectRow
                key={sort}
                label={BACKLINK_SORT_LABELS[sort]}
                selected={sort === settings.backlinksSort}
                onPress={() => {
                  if (sort !== settings.backlinksSort) {
                    haptic('selection')
                    updateSettings({ backlinksSort: sort })
                  }
                  onOpenChange(false)
                }}
              />
            ))}
          </SettingsGroup>
        </div>
      </DrawerContent>
    </Drawer>
  )
}
