import type { ReactElement } from 'react'
import { useOpenMonth } from '@/components/daily-month/daily-zoom'
import { Calendar } from '@/components/icons'
import { PeriodPill } from '@/components/period-pill'
import { addDaysIso, formatShortDate } from '@/lib/dates'
import { useToday } from '@/lib/use-today'
import { useFocusedDailyDate } from '@/providers/focused-daily-provider'
import { useSettings } from '@/providers/settings-provider'
import { effectiveDailyDate } from '@/routing/route'
import { useRouter } from '@/routing/router'

/**
 * Craft's daily navigation (Plan 28 slice 3): a floating ‹ date › pill over
 * the stream's top edge. It names the day being read — the focused day,
 * falling back to the routed one — the chevrons hop to the adjacent day,
 * and the date itself jumps back to today. Floating chrome, never a bar:
 * the stream's content melts under it through the scroll veil.
 *
 * Subscribed to the focused-day value here, not in the stream — the stream
 * deliberately consumes only the (stable) setter so day-to-day focus moves
 * never re-render every mounted editor; this pill is the one thing that
 * re-renders instead.
 */
export function DailyDatePill(): ReactElement | null {
  const { route, navigate } = useRouter()
  const today = useToday()
  const focused = useFocusedDailyDate()
  const { settings } = useSettings()
  const openMonth = useOpenMonth()
  const date = effectiveDailyDate(route, today, focused)
  if (date === null) {
    return null // not a daily surface (the stream never renders one, but stay honest)
  }
  const pill = (
    <PeriodPill
      label={formatShortDate(date, settings.dateFormat)}
      labelTitle="Jump to today"
      onLabel={() => navigate({ kind: 'today' })}
      previousLabel="Previous day"
      nextLabel="Next day"
      onPrevious={() => navigate({ kind: 'daily', date: addDaysIso(date, -1) })}
      onNext={() => navigate({ kind: 'daily', date: addDaysIso(date, 1) })}
    />
  )
  if (openMonth === null) return pill
  // The month view's way in for a mouse (a trackpad pinches in).
  return (
    <div className="flex items-center gap-1.5">
      <div className="pointer-events-auto rounded-full border border-border bg-surface p-0.5 shadow-sm">
        <button
          type="button"
          aria-label="Month view"
          title="Month view · pinch in"
          onClick={openMonth}
          className="app-icon-button text-text-muted hover:text-text"
        >
          <Calendar aria-hidden className="size-3.5" />
        </button>
      </div>
      {pill}
    </div>
  )
}
