import { backlinkSortParts, pickBacklinkSort, type BacklinkSortField } from '@kore/core'
import { ArrowDown, ArrowUp, type Icon } from '@/components/icons'
import { BACKLINK_SORT_FIELDS } from '@/lib/backlink-sort'
import { useSettings } from '@/providers/settings-provider'

/** One sort row of the incoming-backlinks menu. */
export interface BacklinkSortRow {
  field: BacklinkSortField
  label: string
  /** The row is the active sort (it shows the direction arrow). */
  active: boolean
}

/** What the Mac menu and the iPhone sheet render for the backlinks sorts. */
export interface BacklinkSortMenu {
  rows: readonly BacklinkSortRow[]
  /** The active sort's direction arrow and its spoken name. */
  DirectionIcon: Icon
  directionLabel: string
  /** Pick a row: the active one flips its direction, another starts in its natural one. */
  pick: (field: BacklinkSortField) => void
}

/** The persisted `backlinksSort` as menu rows, shared by both platforms' menus. */
export function useBacklinkSortMenu(): BacklinkSortMenu {
  const { settings, updateSettings } = useSettings()
  const { field: activeField, direction } = backlinkSortParts(settings.backlinksSort)
  return {
    rows: BACKLINK_SORT_FIELDS.map((row) => ({ ...row, active: row.field === activeField })),
    DirectionIcon: direction === 'asc' ? ArrowUp : ArrowDown,
    directionLabel: direction === 'asc' ? 'Ascending' : 'Descending',
    pick: (field) =>
      updateSettings({ backlinksSort: pickBacklinkSort(settings.backlinksSort, field) }),
  }
}
