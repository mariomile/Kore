import { useEffect, useState, type CSSProperties, type MouseEvent, type ReactElement } from 'react'
import { weekStartDow, type DayDigest } from '@kore/core'
import { CalendarClock, CheckCircle, NotePlus, type Icon } from '@/components/icons'
import { PeriodPill } from '@/components/period-pill'
import { useDayDigests } from '@/hooks/use-day-digests'
import { useNoteLinkNavigation } from '@/hooks/use-note-link-navigation'
import { usePinch } from '@/hooks/use-pinch'
import { formatDayLabel } from '@/lib/dates'
import {
  addMonths,
  buildMonthGrid,
  monthLabel,
  monthOf,
  monthShortLabel,
  weekdayLabels,
} from '@/lib/month-grid'
import { cn } from '@/lib/utils'
import { useToday } from '@/lib/use-today'
import { useFocusedDailyDate } from '@/providers/focused-daily-provider'
import { useSettings } from '@/providers/settings-provider'
import { effectiveDailyDate } from '@/routing/route'
import { useRouter } from '@/routing/router'
import { isModEvent } from '@meowdown/core'

interface MonthZoomProps {
  /** Back to the day it came from. */
  onClose: () => void
}

/**
 * The daily page zoomed out to its month (pinch in on a day). Each day is a
 * tile with what it holds, from the index: the daily note's first lines,
 * tasks done there, open tasks due that day, notes made that day. Pinch open
 * over a tile (or click it) to read that day; Esc goes back. Pure display:
 * the digests are one grouped read per visible grid.
 */
export function MonthZoom({ onClose }: MonthZoomProps): ReactElement {
  const { settings } = useSettings()
  const { route } = useRouter()
  const today = useToday()
  const focused = useFocusedDailyDate()
  const navigateNoteLink = useNoteLinkNavigation()
  // The day it zoomed out from: its month opens and its tile is marked.
  const date = effectiveDailyDate(route, today, focused) ?? today
  const weekStartsOn = weekStartDow(settings.weekStartDay)
  const [month, setMonth] = useState(() => monthOf(date))
  const grid = buildMonthGrid(month, weekStartsOn)
  const digests = useDayDigests(grid.start, grid.end)
  const [surface, setSurface] = useState<HTMLElement | null>(null)

  // Read a day (a click, or a pinch opening over its tile); ⌘-click puts it
  // in the split pane and keeps the month here.
  const openDay = (day: string, event?: MouseEvent): void => {
    const openInSplit = event !== undefined && isModEvent(event)
    navigateNoteLink({ target: { kind: 'daily', date: day }, openInSplit })
    if (!openInSplit) onClose()
  }

  usePinch(surface, {
    onPinchOut: ({ x, y }) => {
      const tile = document.elementFromPoint(x, y)?.closest<HTMLElement>('[data-day]')
      const day = tile?.dataset.day
      if (day === undefined) onClose()
      else openDay(day)
    },
  })

  // The month takes focus so keys stop reaching the day's editor beneath.
  useEffect(() => {
    surface?.focus({ preventScroll: true })
  }, [surface])

  const inMonth = [...digests.values()].filter((digest) => monthOf(digest.date) === month)
  const stats = [
    { value: inMonth.filter((digest) => digest.preview !== '').length, label: 'days written' },
    { value: sum(inMonth, 'tasksDone'), label: 'tasks done' },
    { value: sum(inMonth, 'notesMade'), label: 'notes made' },
  ]

  return (
    <section
      ref={setSurface}
      tabIndex={-1}
      onKeyDown={(event) => {
        if (event.key === 'Escape') {
          event.preventDefault()
          onClose()
        }
      }}
      aria-label={`${monthLabel(month)}, month view`}
      className="kore-month-zoom absolute inset-0 z-20 flex flex-col overflow-auto bg-surface outline-none px-8 pb-6 pt-10"
      style={{ '--zoom-origin': originOf(grid.weeks, date) } as CSSProperties}
    >
      <header className="flex items-center justify-between gap-4 pb-5">
        <h2 className="text-3xl font-bold tracking-tight text-text">{monthLabel(month)}</h2>
        <PeriodPill
          label={month === monthOf(today) ? 'This month' : monthShortLabel(month)}
          labelTitle="Jump to this month"
          labelDisabled={month === monthOf(today)}
          onLabel={() => setMonth(monthOf(today))}
          previousLabel="Previous month"
          nextLabel="Next month"
          onPrevious={() => setMonth(addMonths(month, -1))}
          onNext={() => setMonth(addMonths(month, 1))}
        />
      </header>

      <div className="grid grid-cols-7 gap-2 pb-2">
        {weekdayLabels(weekStartsOn).map((weekday) => (
          <div key={weekday} className="px-3 text-xs font-medium text-text-muted">
            {weekday}
          </div>
        ))}
      </div>
      <div
        className="grid min-h-[30rem] flex-1 grid-cols-7 gap-2"
        style={{ gridTemplateRows: `repeat(${grid.weeks.length}, minmax(5.5rem, 1fr))` }}
      >
        {grid.weeks.flat().map((cell) => (
          <DayTile
            key={cell.date}
            date={cell.date}
            label={formatDayLabel(cell.date, settings.dateFormat)}
            digest={digests.get(cell.date)}
            inMonth={cell.inMonth}
            isToday={cell.date === today}
            isOrigin={cell.date === date}
            onOpen={openDay}
          />
        ))}
      </div>

      <footer className="flex flex-wrap items-end gap-8 pt-6">
        {stats.map((stat) => (
          <div key={stat.label} className="flex flex-col">
            <span className="text-2xl font-bold tabular-nums text-text">{stat.value}</span>
            <span className="text-xs text-text-muted">{stat.label}</span>
          </div>
        ))}
        <p className="ml-auto text-xs text-text-muted">
          Pinch open on a day to read it · Esc back to the day
        </p>
      </footer>
    </section>
  )
}

interface DayTileProps {
  date: string
  label: string
  digest: DayDigest | undefined
  inMonth: boolean
  isToday: boolean
  isOrigin: boolean
  onOpen: (date: string, event?: MouseEvent) => void
}

function DayTile({
  date,
  label,
  digest,
  inMonth,
  isToday,
  isOrigin,
  onOpen,
}: DayTileProps): ReactElement {
  const day = Number(date.slice(8, 10))
  const open = (digest?.tasksTotal ?? 0) - (digest?.tasksDone ?? 0)
  const marks: { icon: Icon; text: string }[] = []
  if (digest !== undefined) {
    if (digest.tasksDone > 0) marks.push({ icon: CheckCircle, text: `${digest.tasksDone} done` })
    if (digest.tasksDue > 0) marks.push({ icon: CalendarClock, text: `${digest.tasksDue} due` })
    else if (open > 0) marks.push({ icon: CalendarClock, text: `${open} open` })
    if (digest.notesMade > 0)
      marks.push({
        icon: NotePlus,
        text: `${digest.notesMade} ${digest.notesMade === 1 ? 'note' : 'notes'}`,
      })
  }
  return (
    <button
      type="button"
      data-day={date}
      aria-label={label}
      aria-current={isToday ? 'date' : undefined}
      onClick={(event) => onOpen(date, event)}
      className={cn(
        'flex min-w-0 cursor-default flex-col items-start gap-1 overflow-hidden rounded-xl p-3 text-left transition-colors duration-150 ease-swift hover:bg-surface-hover',
        digest !== undefined && 'bg-surface-sunken',
        !inMonth && 'opacity-40',
        isToday && 'ring-2 ring-accent',
        isOrigin && !isToday && 'ring-1 ring-foreground/20',
      )}
    >
      <span
        className={cn('text-sm font-semibold tabular-nums text-text', isToday && 'text-accent')}
      >
        {day}
        {day === 1 || !inMonth ? (
          <span className="ml-1 font-normal text-text-muted">{monthShortLabel(monthOf(date))}</span>
        ) : null}
      </span>
      {digest !== undefined && digest.preview !== '' ? (
        <span
          className={cn(
            'shrink-0 text-xs leading-snug text-text-secondary',
            marks.length > 0 ? 'line-clamp-2' : 'line-clamp-3',
          )}
        >
          {digest.preview}
        </span>
      ) : null}
      {marks.length > 0 ? (
        <span className="mt-auto flex h-5 w-full min-w-0 shrink-0 flex-wrap gap-x-2.5 overflow-hidden">
          {marks.map(({ icon: MarkIcon, text }) => (
            <span
              key={text}
              className="flex h-5 shrink-0 items-center gap-1 whitespace-nowrap text-xs text-text-muted"
            >
              <MarkIcon aria-hidden className="size-3.5" />
              {text}
            </span>
          ))}
        </span>
      ) : null}
    </button>
  )
}

function sum(digests: DayDigest[], key: 'tasksDone' | 'notesMade'): number {
  return digests.reduce((total, digest) => total + digest[key], 0)
}

/** The CSS transform-origin of `date`'s tile, so the month grows out of the day. */
function originOf(weeks: { date: string }[][], date: string): string {
  const row = weeks.findIndex((week) => week.some((cell) => cell.date === date))
  if (row === -1) return '50% 50%'
  const column = weeks[row]!.findIndex((cell) => cell.date === date)
  return `${((column + 0.5) / 7) * 100}% ${((row + 0.5) / weeks.length) * 100}%`
}
