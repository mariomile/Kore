import { useEffect, useRef, useState, type ReactElement } from 'react'
import { isoWeekOfCalendarRow, weekStartDow } from '@kore/core'
import { ChevronDown, Settings } from '@/components/icons'
import { Button } from '@/components/ui/button'
import { useDayDrop } from '@/hooks/use-day-drop'
import { addDaysIso, formatWeekdayShortDate, parseIsoDate } from '@/lib/dates'
import { monthOf } from '@/lib/month-grid'
import { cn } from '@/lib/utils'
import { monthPickTarget, weekAtIndex, weekStartOf } from '@/mobile/calendar'
import { haptic } from '@/lib/haptics'
import { MonthPickerDrawer } from '@/mobile/month-picker-drawer'
import { MonthTitle } from '@/mobile/month-title'
import { useDailyNoteDates } from '@/hooks/use-daily-note-dates'
import { useWeekStrip } from '@/mobile/use-week-strip'
import { WeekRow } from '@/mobile/week-row'
import { useSettings } from '@/providers/settings-provider'
import { weeklyRoute } from '@/routing/route'
import { useRouter } from '@/routing/router'

interface CalendarStripProps {
  /**
   * The day the strip should highlight — the route's selected day, or the
   * destination of an in-flight carousel swipe (the parent hands the swipe
   * target over at pointer-up so the strip and month title lead the route).
   */
  date: string
  /** Today's live ISO date — owned by the parent so the strip and the
   *  parent's select logic share one value (no midnight-rollover skew). */
  today: string
  /**
   * Bumped on an explicit re-arrival at the shown day (Daily tab tapped
   * while already there): re-center the strip on the selection even though
   * `date` didn't change.
   */
  resetSeq: number
  /** Select a day — drives the carousel and the route. */
  onSelect: (date: string) => void
}

/**
 * V1's calendar strip: a month header over a **pageable** week row — seven
 * day-of-week / day-number cells per week, swipe left/right to browse whole
 * weeks, tap a cell to select that day. Browsing moves the header month with
 * the visible week; the strip snaps back to the selection's week whenever the
 * selection itself changes, so strip and carousel stay in lockstep through
 * the parent's `date`. Month changes roll through {@link MonthTitle} rather
 * than swapping. The tappable month title opens {@link MonthPickerDrawer} to
 * jump across months, and a **Today** affordance appears in the header when
 * the selection has wandered off today.
 */
export function CalendarStrip({
  date,
  today,
  resetSeq,
  onSelect,
}: CalendarStripProps): ReactElement {
  const { settings } = useSettings()
  const { navigate } = useRouter()
  // A block held and dragged in the note below can be let go on a day.
  const dayDrop = useDayDrop()
  const { emblaRef, weekWindow, displayedWeekStart, showWeekOf } = useWeekStrip(
    date,
    settings.weekStartDay,
  )
  const dailyNoteDates = useDailyNoteDates(
    weekWindow.start,
    addDaysIso(weekAtIndex(weekWindow, weekWindow.count - 1), 6),
  )

  // Header month: the selection's own month while its week is on screen;
  // while browsing, the visible week's dominant (middle-day) month.
  const selectionWeekStart = weekStartOf(date, settings.weekStartDay)
  const headerDate =
    displayedWeekStart === selectionWeekStart ? date : addDaysIso(displayedWeekStart, 3)
  const showToday = date !== today
  // While a block is dragged the title names the day under the finger: the
  // controls around it step back so the longer line has the bar to itself.
  const flank = cn(
    'transition-opacity duration-150 motion-reduce:transition-none',
    dayDrop.active && 'pointer-events-none opacity-0',
  )

  const jumpToToday = (): void => {
    haptic('selection')
    onSelect(today)
    // Selecting today only moves the strip when `date` changes — re-center
    // explicitly so a browse-away strip snaps back even when already on today.
    showWeekOf(today)
  }

  const visibleWeek = isoWeekOfCalendarRow(displayedWeekStart, weekStartDow(settings.weekStartDay))
  const openWeek = (): void => {
    navigate(weeklyRoute(visibleWeek))
  }

  const openSettings = (): void => {
    navigate({ kind: 'settings' })
  }

  const [monthPickerOpen, setMonthPickerOpen] = useState(false)
  const openMonthPicker = (): void => {
    setMonthPickerOpen(true)
  }
  const pickMonth = (picked: string): void => {
    setMonthPickerOpen(false)
    const target = monthPickTarget(picked, date, today)
    onSelect(target)
    // Selecting the target only moves the strip when `date` changes — picking
    // the selection's own month must still snap a browsed-away strip back.
    showWeekOf(target)
  }

  // An explicit re-arrival doesn't change `date`, so the follow effect won't
  // move a browsed-away strip — re-center it here.
  const lastResetSeq = useRef(resetSeq)
  useEffect(() => {
    if (resetSeq === lastResetSeq.current) {
      return
    }
    lastResetSeq.current = resetSeq
    showWeekOf(date)
  }, [resetSeq, date, showWeekOf])

  return (
    <header
      className="mobile-glass-bar z-30 shrink-0 px-2 pb-1"
      style={{ paddingTop: 'env(safe-area-inset-top)' }}
    >
      {/* Three equal-flanked columns so the month sits at the screen's center
          regardless of the gear (left) and the fading Today button (right). */}
      <div className="grid grid-cols-[1fr_auto_1fr] items-center gap-1 px-1 py-1">
        <div className={cn('justify-self-start', flank)} inert={dayDrop.active}>
          <Button
            variant="ghost"
            size="icon"
            className="touch-target size-9 rounded-full bg-surface-hover"
            aria-label="Settings"
            onClick={openSettings}
          >
            <Settings />
          </Button>
        </div>
        <h1 className="min-w-0 text-center text-base font-semibold">
          {dayDrop.active ? (
            <span aria-live="polite" className="block truncate">
              {dayDrop.hotDate === null
                ? 'Drop on a day'
                : `Move to ${formatWeekdayShortDate(parseIsoDate(dayDrop.hotDate), settings.dateFormat)}`}
            </span>
          ) : (
            <button
              type="button"
              aria-label="Change month"
              className="touch-target flex min-w-0 items-center gap-1"
              onClick={openMonthPicker}
            >
              <MonthTitle month={monthOf(headerDate)} />
              <ChevronDown aria-hidden className="size-4 shrink-0 text-text-muted" />
            </button>
          )}
        </h1>
        <div
          className={cn('flex items-center gap-1.5 justify-self-end', flank)}
          inert={dayDrop.active}
        >
          <Button
            variant="ghost"
            size="sm"
            aria-hidden={!showToday || undefined}
            inert={!showToday}
            className={cn(
              'touch-target rounded-full bg-surface-hover transition-opacity duration-150 motion-reduce:transition-none',
              showToday ? 'opacity-100' : 'pointer-events-none opacity-0',
            )}
            onClick={jumpToToday}
          >
            Today
          </Button>
          {/* The visible week's note: follows the strip while browsing, so
              the pill always names the seven days under it. */}
          <Button
            variant="ghost"
            size="sm"
            aria-label={`Open week ${visibleWeek.week}`}
            className="touch-target rounded-full bg-surface-hover tabular-nums"
            onClick={openWeek}
          >
            W{visibleWeek.week}
          </Button>
        </div>
      </div>
      {/* `overflow: clip` with the class as pre-iOS-16 fallback: see the day
          carousel's viewport. */}
      <div className="overflow-hidden" style={{ overflow: 'clip' }} ref={emblaRef}>
        <div className="flex">
          {Array.from({ length: weekWindow.count }, (_, index) => {
            const weekStart = weekAtIndex(weekWindow, index)
            const weekEnd = addDaysIso(weekStart, 6)
            const contains = (day: string): boolean => day >= weekStart && day <= weekEnd
            return (
              <WeekRow
                key={weekStart}
                weekStart={weekStart}
                selectedDay={contains(date) ? date : null}
                todayDay={contains(today) ? today : null}
                dailyNoteDates={dailyNoteDates}
                onSelect={onSelect}
                dropTarget={dayDrop.active ? dayDrop.targetProps : undefined}
                hotDay={
                  dayDrop.hotDate !== null && contains(dayDrop.hotDate) ? dayDrop.hotDate : null
                }
              />
            )
          })}
        </div>
      </div>
      <MonthPickerDrawer
        open={monthPickerOpen}
        onOpenChange={setMonthPickerOpen}
        month={monthOf(headerDate)}
        selected={monthOf(date)}
        today={monthOf(today)}
        onPick={pickMonth}
      />
    </header>
  )
}
