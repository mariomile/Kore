import type { ReactElement } from 'react'
import { weekStartDow } from '@kore/core'
import { useDayDrop } from '@/hooks/use-day-drop'
import { addDaysIso, formatWeekdayShortDate, parseIsoDate } from '@/lib/dates'
import { buildMonthGrid, monthOf, monthShortLabel, weekdayLabels } from '@/lib/month-grid'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'

/** Weeks shown while a block is carried: this one and the four after it. */
const WEEKS = 5

/** The `WEEKS` weeks starting with the one that holds `today`. */
function comingWeeks(today: string, weekStartsOn: 0 | 1 | 6): string[][] {
  const first = buildMonthGrid(monthOf(today), weekStartsOn).weeks.find((week) =>
    week.some((cell) => cell.date === today),
  )
  const start = first?.[0]?.date ?? today
  return Array.from({ length: WEEKS }, (_, week) =>
    Array.from({ length: 7 }, (_, day) => addDaysIso(start, week * 7 + day)),
  )
}

/**
 * While a block is dragged out of a note by its grip, the sidebar wakes a
 * calendar of the coming weeks over its sections: hovering a day swells it,
 * letting go moves the block into that day's note. Gone once the drag ends.
 */
export function SidebarDayDrop({ today }: { today: string }): ReactElement | null {
  const { active, hotDate, targetProps } = useDayDrop()
  const { settings } = useSettings()
  if (!active) {
    return null
  }
  const weekStartsOn = weekStartDow(settings.weekStartDay)
  const weeks = comingWeeks(today, weekStartsOn)
  const heading =
    hotDate === null
      ? 'Drop on a day'
      : `Move to ${formatWeekdayShortDate(parseIsoDate(hotDate), settings.dateFormat)}`

  return (
    <div
      aria-label="Move to a day"
      className="absolute inset-x-2 top-1 z-10 rounded-xl bg-popover p-3 shadow-md ring-1 ring-foreground/10 duration-150 ease-swift animate-in fade-in-0 zoom-in-95"
    >
      <div
        aria-live="polite"
        className="truncate px-1 pb-2 text-xs font-medium text-text-secondary"
      >
        {heading}
      </div>
      <div className="grid grid-cols-7 text-center">
        {weekdayLabels(weekStartsOn).map((weekday) => (
          <div key={weekday} className="pb-1 text-2xs font-medium text-text-muted">
            {weekday}
          </div>
        ))}
        {weeks.flat().map((date) => {
          const hot = date === hotDate
          const day = Number(date.slice(8, 10))
          return (
            <div
              key={date}
              {...targetProps(date)}
              aria-label={formatWeekdayShortDate(parseIsoDate(date), settings.dateFormat)}
              className="grid h-8 place-items-center"
            >
              <span
                className={cn(
                  'pointer-events-none grid size-7 place-items-center rounded-full text-xs tabular-nums transition-[transform,background-color,color] duration-150 ease-swift',
                  date < today && 'text-text-muted',
                  date === today && 'font-semibold text-accent',
                  hot && 'scale-110 bg-accent-fill font-semibold text-text-on-brand shadow-sm',
                )}
              >
                {day === 1 ? monthShortLabel(monthOf(date)) : day}
              </span>
            </div>
          )
        })}
      </div>
    </div>
  )
}
