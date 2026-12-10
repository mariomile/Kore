import type { ReactElement } from 'react'
import { isIsoWeekStart } from '@kore/core'
import { AwayCard } from '@/components/agent-ink/away-card'
import { WeekEyebrow } from '@/components/weekly/week-entry-points'
import { formatDayLabel } from '@/lib/dates'
import { cn } from '@/lib/utils'
import { useSettings } from '@/providers/settings-provider'

interface DailyDayHeadingProps {
  date: string
  isToday: boolean
  /** The content gutter both daily layouts share (`kore-content-gutter`). */
  gutterClassName: string
  /** A press on the date: focus the day's note at its top. */
  onClick: () => void
}

/**
 * What sits over a day's note in both daily layouts: Monday's week eyebrow
 * and the date as the day's display-sized subject, today tinted brand. The
 * hairline under it belongs to the content column (the inner span), not the
 * pane edge.
 */
export function DailyDayHeading({
  date,
  isToday,
  gutterClassName,
  onClick,
}: DailyDayHeadingProps): ReactElement {
  const { settings } = useSettings()
  return (
    <>
      {/* Each week opens from its first day: a quiet eyebrow over Monday's
        subject, the only week marker. */}
      {isIsoWeekStart(date) ? (
        <WeekEyebrow date={date} className={cn('mb-2', gutterClassName)} />
      ) : null}
      <h2
        className={cn('kore-daily-subject mb-4', gutterClassName, isToday && 'text-accent')}
        onClick={onClick}
      >
        <span className="block border-b border-border pb-3">
          {formatDayLabel(date, settings.dateFormat)}
        </span>
      </h2>
      {/* What agents did since you last worked, opening today. */}
      {isToday ? <AwayCard className={gutterClassName} /> : null}
    </>
  )
}
