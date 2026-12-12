import { useCallback, useSyncExternalStore, type DragEvent } from 'react'
import { dailyPath, type DateFormat } from '@kore/core'
import { branchDragOut, DROP_TARGET_ATTRIBUTE, hoverBranchDragOut } from '@/editor/branch-drag-out'
import type { MoveDestination } from '@/editor/move-branch'
import { formatDayLabel } from '@/lib/dates'
import { haptic } from '@/lib/haptics'
import { useSettings } from '@/providers/settings-provider'

export interface DayDropTargetProps {
  /** Names the day to a touch drag (`liftBranchByTouch`). */
  readonly [DROP_TARGET_ATTRIBUTE]: string
  readonly onDragEnter: (event: DragEvent<HTMLElement>) => void
  readonly onDragOver: (event: DragEvent<HTMLElement>) => void
  readonly onDragLeave: (event: DragEvent<HTMLElement>) => void
  readonly onDrop: (event: DragEvent<HTMLElement>) => void
}

export interface DayDrop {
  /** Whether a block is being carried out of a note right now. */
  readonly active: boolean
  /** The day the block would land in if let go now, on any calendar. */
  readonly hotDate: string | null
  /** The handlers that make a day's cell take the block. */
  readonly targetProps: (date: string) => DayDropTargetProps | undefined
}

/** Where a block let go on `date` goes: that day's daily note. */
export function dayDestination(date: string, dateFormat: DateFormat): MoveDestination {
  return { path: dailyPath(date), target: date, title: formatDayLabel(date, dateFormat) }
}

/**
 * Days that take a block dragged out of a note by its grip: hovering a day
 * marks it (a snap), letting go moves the block into that day's daily note
 * (created if it isn't there yet). One hook per calendar, not per cell.
 */
export function useDayDrop(): DayDrop {
  const drag = useSyncExternalStore(branchDragOut.subscribe, branchDragOut.get)
  const { settings } = useSettings()
  const move = drag?.move ?? null

  const targetProps = useCallback(
    (date: string): DayDropTargetProps | undefined => {
      if (move === null) return undefined
      const take = (event: DragEvent<HTMLElement>): void => {
        event.preventDefault()
        event.dataTransfer.dropEffect = 'move'
        if (branchDragOut.get()?.over !== date) {
          haptic('snap')
          hoverBranchDragOut(date)
        }
      }
      return {
        [DROP_TARGET_ATTRIBUTE]: date,
        onDragEnter: take,
        onDragOver: take,
        onDragLeave: (event) => {
          if (event.currentTarget.contains(event.relatedTarget as Node | null)) return
          if (branchDragOut.get()?.over === date) hoverBranchDragOut(null)
        },
        onDrop: (event) => {
          event.preventDefault()
          hoverBranchDragOut(null)
          haptic('drop')
          void move(dayDestination(date, settings.dateFormat))
        },
      }
    },
    [move, settings.dateFormat],
  )

  return { active: drag !== null, hotDate: drag?.over ?? null, targetProps }
}
