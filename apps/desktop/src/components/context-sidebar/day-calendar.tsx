import { useState, type ReactElement } from 'react'
import { isoWeekOfCalendarRow, weekStartDow } from '@kore/core'
import { CalendarDays, ChevronLeft, ChevronRight } from '@/components/icons'
import { ShortcutKeys } from '@/components/shortcut-keys'
import { Tooltip, TooltipContent, TooltipTrigger } from '@/components/ui/tooltip'
import { useDailyNoteDates } from '@/hooks/use-daily-note-dates'
import { useDayDrop } from '@/hooks/use-day-drop'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { useOpenWeek } from '@/hooks/use-open-week'
import { keybindingFor } from '@/lib/commands/app-commands'
import { formatDayLabel } from '@/lib/dates'
import { addMonths, buildMonthGrid, monthLabel, monthOf, weekdayLabels } from '@/lib/month-grid'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'
import { routesEqual, weeklyRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { isModEvent } from '@meowdown/core'

interface DayCalendarProps {
  /** The day the sidebar describes (highlighted as selected). */
  selectedDate: string
  /** Today's live ISO date. */
  today: string
}

/** A quiet week-number column, then the seven days. */
const WEEK_GRID = 'grid grid-cols-[1.5rem_repeat(7,minmax(0,1fr))]'

/**
 * The week number left of a calendar row: opens that week's note. Muted
 * like the weekday labels so the days stay the calendar's subject; the
 * open week's number sits on the selected day's wash.
 */
function WeekNumberButton({
  firstDay,
  weekStartsOn,
}: {
  firstDay: string
  weekStartsOn: 0 | 1 | 6
}): ReactElement {
  const { route } = useRouter()
  const openWeek = useOpenWeek()
  const week = isoWeekOfCalendarRow(firstDay, weekStartsOn)
  const open = routesEqual(route, weeklyRoute(week))
  return (
    <button
      type="button"
      aria-label={`Week ${week.week}`}
      title={`Open week ${week.week}`}
      aria-pressed={open}
      onClick={(event) => openWeek(week, event)}
      className={cn(
        'my-0.5 cursor-default rounded-md text-[10px] font-medium tabular-nums text-text-muted/70 transition-colors duration-100 hover:bg-surface-hover hover:text-text',
        open && 'bg-surface-active text-text',
      )}
    >
      {week.week}
    </button>
  )
}

const TODAY_BINDING = keybindingFor('nav.today')

const HEADER_BUTTON_CLASS =
  'cursor-default rounded-md transition-colors duration-100 hover:bg-surface-hover hover:text-text'

/**
 * Compact month calendar: weeks start per the week-start setting, the
 * selected day (and today) sit on the same quiet `surface-active` wash the
 * rest of the chrome uses — not an inverse or accent fill — and days that
 * already have a daily note carry a dot marker revealed while the pointer is
 * over the calendar (an indexed `dailyDate` row — daily files exist only
 * once written, so a row means real content). Clicking a day navigates to
 * it; modifier-clicking opens that daily note in the split pane beside this
 * one. The month view follows the selected day, and the calendar glyph
 * between the month arrows jumps back to today.
 */
export function DayCalendar({ selectedDate, today }: DayCalendarProps): ReactElement {
  const { navigate } = useRouter()
  const navigateNoteLink = useNoteLinkNavigation()
  const { settings } = useSettings()
  const weekStartsOn = weekStartDow(settings.weekStartDay)

  const [month, setMonth] = useState(() => monthOf(selectedDate))
  // Render-time state adjustment (not an effect): navigating to another day
  // re-anchors the visible month before the stale grid can paint.
  const [lastSelected, setLastSelected] = useState(selectedDate)
  if (selectedDate !== lastSelected) {
    setLastSelected(selectedDate)
    setMonth(monthOf(selectedDate))
  }

  const grid = buildMonthGrid(month, weekStartsOn)
  const noted = useDailyNoteDates(grid.start, grid.end)
  // A block carried out of a note by its grip lands on the day it is let go on.
  const { hotDate, targetProps } = useDayDrop()

  return (
    <div aria-label="Calendar" className="group min-w-36">
      <header className="flex items-center justify-between px-4 py-4">
        <div className="cursor-default text-sm font-semibold text-text">{monthLabel(month)}</div>
        {/* window-drag-control lifts the buttons above the WindowDragRegion strip
            overlaying the title-bar band (see NavigateArrows for the contract). */}
        <nav className="window-drag-control flex items-center justify-center space-x-1 text-text-muted">
          <button
            type="button"
            aria-label="Previous month"
            onClick={() => setMonth(addMonths(month, -1))}
            className={HEADER_BUTTON_CLASS}
          >
            <ChevronLeft aria-hidden className="size-4" />
          </button>
          <Tooltip>
            <TooltipTrigger
              render={
                <button
                  type="button"
                  aria-label="Jump to today"
                  onClick={() => navigate({ kind: 'today' })}
                  className={HEADER_BUTTON_CLASS}
                >
                  <CalendarDays aria-hidden className="size-4" />
                </button>
              }
            />
            <TooltipContent>
              Jump to Today {TODAY_BINDING && <ShortcutKeys binding={TODAY_BINDING} />}
            </TooltipContent>
          </Tooltip>
          <button
            type="button"
            aria-label="Next month"
            onClick={() => setMonth(addMonths(month, 1))}
            className={HEADER_BUTTON_CLASS}
          >
            <ChevronRight aria-hidden className="size-4" />
          </button>
        </nav>
      </header>

      <div>
        <div className={cn(WEEK_GRID, 'px-4 text-center')}>
          <div aria-hidden />
          {weekdayLabels(weekStartsOn).map((weekday) => (
            <div key={weekday} className="py-2 text-xs font-medium text-text">
              {weekday}
            </div>
          ))}
        </div>

        <div className="px-4 py-2">
          {grid.weeks.map((week) => (
            <div key={week[0]!.date} className={cn(WEEK_GRID, 'text-center')}>
              <WeekNumberButton firstDay={week[0]!.date} weekStartsOn={weekStartsOn} />
              {week.map((cell) => {
                const isSelected = cell.date === selectedDate
                const isToday = cell.date === today
                const isHot = cell.date === hotDate
                return (
                  <button
                    key={cell.date}
                    {...targetProps(cell.date)}
                    type="button"
                    aria-label={formatDayLabel(cell.date, settings.dateFormat)}
                    aria-current={isToday ? 'date' : undefined}
                    aria-pressed={isSelected}
                    onClick={(event) =>
                      navigateNoteLink({
                        target: { kind: 'daily', date: cell.date },
                        openInSplit: isModEvent(event),
                      })
                    }
                    className={cn(
                      'relative cursor-default py-1.5 text-xs',
                      // Today stays fully visible even as an adjacent-month
                      // padding cell (a fix over V1, which dims it there too).
                      !cell.inMonth && !isSelected && !isToday && 'opacity-20',
                    )}
                  >
                    {isSelected || isToday || isHot ? (
                      <span
                        aria-hidden
                        className={cn(
                          'absolute left-1/2 top-1/2 -ml-4 -mt-4 block h-8 w-8 rounded-md bg-surface-active transition-transform duration-150 ease-swift',
                          isHot && 'scale-110 bg-accent-fill shadow-sm',
                        )}
                      />
                    ) : null}

                    {noted.has(cell.date) ? (
                      <span
                        aria-hidden
                        data-testid={`note-dot-${cell.date}`}
                        className="pointer-events-none absolute bottom-1 left-1/2 -ml-0.5 h-1 w-1 rounded-full bg-surface-inverse/50 opacity-0 transition-opacity group-hover:opacity-100"
                      />
                    ) : null}

                    <span
                      className={cn(
                        'relative block tabular-nums',
                        isSelected && 'font-bold',
                        isHot && 'font-semibold text-text-on-brand',
                      )}
                    >
                      {Number(cell.date.slice(8, 10))}
                    </span>
                  </button>
                )
              })}
            </div>
          ))}
        </div>
      </div>
    </div>
  )
}
