import { useState, type ReactElement } from 'react'
import { MoreHorizontal } from '@/components/icons'
import { Drawer, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { BacklinkSortArrow } from '@/components/backlink-sort-arrow'
import { useBacklinkSortMenu } from '@/hooks/use-backlink-sort-menu'
import { haptic } from '@/lib/haptics'
import { SettingsGroup, SettingsSelectRow } from '@/mobile/settings-list'

interface BacklinksMenuSheetProps {
  /** Expand (`true`) or collapse every group of the section. */
  onSetAll: (expanded: boolean) => void
}

/**
 * The incoming-backlinks "⋯" button on iPhone and its sheet — the Mac menu's
 * rows (`BacklinksMenu`) in the shape of the Notes tab's sort sheet:
 * Expand all / Collapse all (which close the sheet), then the sorts, where
 * the active one shows its direction and a second tap flips it, so the sheet
 * stays open for that.
 */
export function BacklinksMenuSheet({ onSetAll }: BacklinksMenuSheetProps): ReactElement {
  const { rows, ascending, pick } = useBacklinkSortMenu()
  const [open, setOpen] = useState(false)
  const setAll = (expanded: boolean): void => {
    haptic('selection')
    onSetAll(expanded)
    setOpen(false)
  }
  return (
    <>
      {/* The 44pt hit area wraps a circle sized to the header's text. */}
      <button
        type="button"
        aria-label="Backlinks options"
        aria-haspopup="dialog"
        onClick={() => setOpen(true)}
        className="group flex size-11 shrink-0 items-center justify-center"
      >
        <span className="flex size-7 items-center justify-center rounded-full bg-surface-hover text-text-muted transition-colors group-active:bg-surface-active">
          <MoreHorizontal aria-hidden className="size-4" />
        </span>
      </button>
      <Drawer open={open} onOpenChange={setOpen}>
        <DrawerContent aria-label="Backlinks options">
          <div className="flex h-14 shrink-0 items-end justify-center px-12 pb-1">
            <DrawerTitle className="truncate px-0 pt-0 pb-2.5 text-center text-[17px] font-semibold">
              Incoming backlinks
            </DrawerTitle>
          </div>
          <div className="flex flex-col gap-6 px-4 pt-4 pb-8">
            <SettingsGroup>
              <SettingsSelectRow label="Expand all" selected={false} onPress={() => setAll(true)} />
              <SettingsSelectRow
                label="Collapse all"
                selected={false}
                onPress={() => setAll(false)}
              />
            </SettingsGroup>
            <SettingsGroup>
              {rows.map(({ field, label, active }) => (
                <SettingsSelectRow
                  key={field}
                  label={label}
                  selected={active}
                  indicator={
                    <BacklinkSortArrow
                      ascending={ascending}
                      className="size-4 shrink-0 text-primary"
                    />
                  }
                  onPress={() => {
                    haptic('selection')
                    pick(field)
                  }}
                />
              ))}
            </SettingsGroup>
          </div>
        </DrawerContent>
      </Drawer>
    </>
  )
}
