import { memo, useState, type ReactElement } from 'react'
import { format } from 'date-fns'
import { addDaysIso, parseIsoDate } from '@/lib/dates'
import type { DayDropTargetProps } from '@/hooks/use-day-drop'
import { cn } from '@/lib/utils'
import { haptic } from '@/lib/haptics'

interface WeekRowProps {
  /** The ISO date of this week's first day (per the week-start setting). */
  weekStart: string
  /** The selected day when it falls in this week, else `null`. */
  selectedDay: string | null
  /** Today when it falls in this week, else `null`. */
  todayDay: string | null
  /** Dates backed by an indexed daily note. */
  dailyNoteDates: ReadonlySet<string>
  /** Select a day — drives the carousel and the route. */
  onSelect: (date: string) => void
  /** While a block is carried out of a note, what makes a day take it. */
  dropTarget?: ((date: string) => DayDropTargetProps | undefined) | undefined
  /** The day under the carried block, when it falls in this week. */
  hotDay?: string | null | undefined
}

/**
 * One week slide of the calendar strip: seven day-of-week / day-number cells,
 * the selected day circled, today dotted (V1's presentation). The selection
 * circle is a single shared element that slides between the row's days.
 * Memoized on the narrowed `selectedDay`/`todayDay` props so the dozens of
 * off-screen week slides skip re-rendering when the selection moves within
 * another week.
 */
function WeekRowComponent({
  weekStart,
  selectedDay,
  todayDay,
  dailyNoteDates,
  onSelect,
  dropTarget,
  hotDay,
}: WeekRowProps): ReactElement {
  const days = Array.from({ length: 7 }, (_, index) => addDaysIso(weekStart, index))
  const selectedIndex = selectedDay ? days.indexOf(selectedDay) : -1
  // The circle zooms in only when the selection *arrives* in an
  // already-mounted row (paging across weeks). A row that mounts with the
  // selection inside it, which is every launch and every return to Daily,
  // shows the circle in place from its first frame: at launch the zoom
  // started under a busy main thread and left today as a bare white number
  // for most of a second. Flips once, the first time the selection leaves.
  const [animateArrival, setAnimateArrival] = useState(() => selectedIndex < 0)
  if (selectedIndex < 0 && !animateArrival) {
    setAnimateArrival(true)
  }
  return (
    <div className="relative flex min-w-0 flex-[0_0_100%]">
      {selectedIndex >= 0 && (
        /* One circle per row, translated to the selected column, so moving
           within the week slides it behind the day numbers (the buttons are
           `relative` and paint above). It mounts only when the selection
           enters this week, and a mount-time transform doesn't transition, so
           it appears at the right column instead of sliding from a stale
           one. The wrapper mirrors a cell's column structure (invisible
           weekday glyph, then the circle) so it lands exactly behind the
           number for any font metrics. */
        <span
          aria-hidden
          className="pointer-events-none absolute inset-y-0 left-0 flex w-[calc(100%/7)] flex-col items-center gap-0.5 py-1 transition-transform duration-200 ease-out motion-reduce:transition-none"
          style={{ transform: `translateX(${selectedIndex * 100}%)` }}
        >
          <span aria-hidden className="invisible text-[11px] font-medium">
            M
          </span>
          <span
            data-testid="week-selection-circle"
            className={cn(
              'size-8 rounded-full bg-primary',
              animateArrival &&
                'animate-in duration-200 fade-in zoom-in-75 motion-reduce:animate-none',
            )}
          />
        </span>
      )}
      {days.map((day) => {
        const selected = day === selectedDay
        const isToday = day === todayDay
        const hasDailyNote = dailyNoteDates.has(day)
        const hot = day === hotDay
        return (
          <button
            key={day}
            {...dropTarget?.(day)}
            type="button"
            aria-label={`${format(parseIsoDate(day), 'EEEE, MMMM do')}${hasDailyNote ? ', has daily note' : ''}`}
            aria-current={selected ? 'date' : undefined}
            onClick={() => {
              haptic('selection')
              onSelect(day)
            }}
            className="relative flex flex-1 flex-col items-center gap-0.5 py-1"
          >
            <span className="text-[11px] font-medium text-text-muted">
              {format(parseIsoDate(day), 'EEEEE')}
            </span>
            <span
              className={cn(
                'flex size-8 items-center justify-center rounded-full text-sm tabular-nums transition-colors duration-200',
                selected && 'font-semibold text-primary-foreground',
                !selected && isToday && 'font-semibold text-primary',
                !selected && !isToday && 'text-text',
                // A carried block over this day: it swells, as in the Mac's day drop.
                'transition-[transform,background-color,color] ease-swift motion-reduce:transition-none',
                hot && 'scale-110 bg-accent-fill font-semibold text-text-on-brand shadow-sm',
              )}
            >
              {format(parseIsoDate(day), 'd')}
            </span>
            {/* A daily note takes the strip's marker slot. Otherwise it keeps
                V1's Today dot when today is not selected. */}
            <span
              aria-hidden
              data-testid={hasDailyNote ? `note-dot-${day}` : undefined}
              className={cn(
                'size-1 rounded-full',
                hasDailyNote
                  ? 'bg-text-muted opacity-50'
                  : !selected && isToday
                    ? 'bg-primary'
                    : 'bg-transparent',
              )}
            />
          </button>
        )
      })}
    </div>
  )
}

export const WeekRow = memo(WeekRowComponent)
