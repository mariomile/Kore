import type { ReactElement } from 'react'
import { ChevronRight } from '@/components/icons'
import { OnThisDayList } from '@/components/on-this-day/on-this-day-list'
import { hasOnThisDay, useOnThisDay } from '@/components/on-this-day/use-on-this-day'
import { useBacklinkNavigation } from '@/hooks/use-backlink-navigation'
import { useSessionFlag } from '@/lib/use-session-flag'
import { cn } from '@/lib/utils'

interface OnThisDayProps {
  /** The day slide's ISO date. */
  date: string
  /** Extra classes for the section root (the host surface's gutter). */
  className?: string
}

/**
 * "On this day" under an iPhone daily note, below its incoming backlinks and
 * in the same touch chrome: a 44pt header that folds the section. Tapping an
 * earlier year's card swipes the carousel to that date; a note opens the
 * note screen. Renders nothing when the vault has nothing for the day.
 * Starts folded (Mario, 2026-12-13); unfolding holds for the session, on
 * every slide of the carousel at once.
 */
export function OnThisDay({ date, className }: OnThisDayProps): ReactElement | null {
  const onThisDay = useOnThisDay(date)
  const { openSource } = useBacklinkNavigation()
  const [expanded, setExpanded] = useSessionFlag('kore.on-this-day-expanded', false)
  if (!hasOnThisDay(onThisDay)) {
    return null
  }
  return (
    <section aria-label="On this day" className={cn('mt-6', className)}>
      <h3 className="text-sm font-medium text-text-muted">
        <button
          type="button"
          aria-expanded={expanded}
          onClick={() => setExpanded(!expanded)}
          className="flex min-h-11 w-full items-center gap-2 text-left"
        >
          <ChevronRight
            aria-hidden
            className={cn('size-4 shrink-0 transition-transform', expanded && 'rotate-90')}
          />
          <span>On this day</span>
        </button>
      </h3>
      {expanded ? (
        <div className="pl-6">
          <OnThisDayList date={date} onThisDay={onThisDay} onOpen={openSource} touch />
        </div>
      ) : null}
    </section>
  )
}
