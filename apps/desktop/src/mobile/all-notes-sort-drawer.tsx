import type { ReactElement } from 'react'
import {
  ALL_NOTES_SORT_DEFAULT_DIRECTION,
  allNotesSortFrom,
  allNotesSortParts,
  type AllNotesSort,
  type AllNotesSortDirection,
  type AllNotesSortField,
} from '@kore/core'
import { Drawer, DrawerContent, DrawerTitle } from '@/components/ui/drawer'
import { haptic } from '@/lib/haptics'
import { SettingsGroup, SettingsSegmentedRow, SettingsSelectRow } from '@/mobile/settings-list'

const FIELDS: readonly { field: AllNotesSortField; label: string }[] = [
  { field: 'updated', label: 'Last updated' },
  { field: 'opened', label: 'Last opened' },
  { field: 'title', label: 'Title' },
]

/**
 * Each field's directions, in reading order (its natural direction first).
 * Last opened reads only one way: the notes you opened least recently are
 * what Last updated, oldest first, already finds.
 */
const DIRECTIONS: Record<
  AllNotesSortField,
  readonly { value: AllNotesSortDirection; label: string }[]
> = {
  updated: [
    { value: 'desc', label: 'Newest first' },
    { value: 'asc', label: 'Oldest first' },
  ],
  opened: [{ value: 'desc', label: 'Recent first' }],
  title: [
    { value: 'asc', label: 'A to Z' },
    { value: 'desc', label: 'Z to A' },
  ],
}

const PINNED_FOOTER = 'Pinned notes always stay on top.'

/** The sort's one-line spoken summary, for the trigger's accessible name. */
export function allNotesSortSummary(sort: AllNotesSort): string {
  const { field, direction } = allNotesSortParts(sort)
  const fieldLabel = FIELDS.find((entry) => entry.field === field)!.label
  if (DIRECTIONS[field].length === 1) {
    return fieldLabel
  }
  const directionLabel = DIRECTIONS[field].find((entry) => entry.value === direction)!.label
  return `${fieldLabel}, ${directionLabel}`
}

interface AllNotesSortDrawerProps {
  open: boolean
  onOpenChange: (open: boolean) => void
  sort: AllNotesSort
  onSortChange: (sort: AllNotesSort) => void
}

/**
 * The Notes tab's sort sheet — the same persisted `allNotesSort` as the Mac
 * list's Sort menu, split into the field (a checked list) and its direction
 * (a segmented row), the iOS Settings way the type page's view options use.
 * Choices apply live and the sheet stays open, so a field and its direction
 * are one visit; it dismisses by drag or tapping outside.
 */
export function AllNotesSortDrawer({
  open,
  onOpenChange,
  sort,
  onSortChange,
}: AllNotesSortDrawerProps): ReactElement {
  const { field, direction } = allNotesSortParts(sort)
  const directions = DIRECTIONS[field]
  // A field that reads one way has no Order row; the footer moves up with it.
  const hasOrder = directions.length > 1
  const pickField = (next: AllNotesSortField): void => {
    if (next === field) {
      return
    }
    haptic('selection')
    onSortChange(allNotesSortFrom(next, ALL_NOTES_SORT_DEFAULT_DIRECTION[next]))
  }
  return (
    <Drawer open={open} onOpenChange={onOpenChange}>
      <DrawerContent aria-label="Sort notes">
        <div className="flex h-14 shrink-0 items-end justify-center px-12 pb-1">
          <DrawerTitle className="truncate px-0 pt-0 pb-2.5 text-center text-[17px] font-semibold">
            Sort
          </DrawerTitle>
        </div>
        <div className="flex flex-col gap-6 px-4 pt-4 pb-8">
          <SettingsGroup header="Sort by" footer={hasOrder ? null : PINNED_FOOTER}>
            {FIELDS.map((entry) => (
              <SettingsSelectRow
                key={entry.field}
                label={entry.label}
                selected={entry.field === field}
                onPress={() => pickField(entry.field)}
              />
            ))}
          </SettingsGroup>
          {hasOrder ? (
            <SettingsGroup footer={PINNED_FOOTER}>
              <SettingsSegmentedRow
                label="Order"
                value={direction}
                options={directions}
                onChange={(next) => {
                  haptic('selection')
                  onSortChange(allNotesSortFrom(field, next))
                }}
              />
            </SettingsGroup>
          ) : null}
        </div>
      </DrawerContent>
    </Drawer>
  )
}
