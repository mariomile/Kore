import type { ReactElement, ReactNode } from 'react'
import { format } from 'date-fns'
import type { DayNote, OnThisDay } from '@kore/core'
import { Note } from '@/components/icons'
import { parseIsoDate } from '@/lib/dates'
import type { ModClickEvent } from '@/lib/windows/open-in-new-window'
import { cn } from '@/lib/utils'

interface OnThisDayListProps {
  /** The day the list describes, ISO `YYYY-MM-DD`. */
  date: string
  onThisDay: OnThisDay
  /** Open a surfaced note; `event` lets ⌘-click split on the Mac. */
  onOpen: (path: string, event?: ModClickEvent) => void
  /** iPhone sizing: 44pt rows and body-size text. */
  touch?: boolean
}

/** "1 year ago", "3 years ago". */
export function yearsAgoLabel(years: number): string {
  return years === 1 ? '1 year ago' : `${years} years ago`
}

/**
 * The body of "On this day", one component for the Mac sidebar and the
 * iPhone day: notes created that day, then each earlier year with its daily
 * note as a card (the words you wrote, not just a date) and the notes made
 * that day as rows. Pure presentation; the caller owns loading and the
 * section chrome.
 */
export function OnThisDayList({
  date,
  onThisDay,
  onOpen,
  touch = false,
}: OnThisDayListProps): ReactElement {
  const year = Number(date.slice(0, 4))
  const monthDay = date.slice(4)
  return (
    <div className={cn('space-y-4', touch ? 'pt-1' : 'pt-0.5')}>
      {onThisDay.made.length > 0 ? (
        <YearGroup label="Created this day" touch={touch}>
          {onThisDay.made.map((note) => (
            <NoteRow key={note.path} note={note} onOpen={onOpen} touch={touch} />
          ))}
        </YearGroup>
      ) : null}
      {onThisDay.years.map((entry) => (
        <YearGroup
          key={entry.year}
          label={yearsAgoLabel(year - entry.year)}
          detail={format(parseIsoDate(`${entry.year}${monthDay}`), 'EEE yyyy')}
          touch={touch}
        >
          {entry.daily === null ? null : (
            <DailyCard note={entry.daily} onOpen={onOpen} touch={touch} />
          )}
          {entry.made.map((note) => (
            <NoteRow key={note.path} note={note} onOpen={onOpen} touch={touch} />
          ))}
        </YearGroup>
      ))}
    </div>
  )
}

interface YearGroupProps {
  label: string
  detail?: string
  touch: boolean
  children: ReactNode
}

function YearGroup({ label, detail, touch, children }: YearGroupProps): ReactElement {
  return (
    <section aria-label={detail === undefined ? label : `${label}, ${detail}`}>
      <h4
        className={cn(
          'mb-1 flex items-baseline justify-between gap-2 font-medium text-text-muted',
          touch ? 'text-xs' : 'px-3 text-2xs',
        )}
      >
        <span>{label}</span>
        {detail === undefined ? null : <span className="tabular-nums">{detail}</span>}
      </h4>
      <div className="space-y-0.5">{children}</div>
    </section>
  )
}

interface NoteButtonProps {
  note: DayNote
  onOpen: (path: string, event?: ModClickEvent) => void
  touch: boolean
}

function DailyCard({ note, onOpen, touch }: NoteButtonProps): ReactElement {
  return (
    <button
      type="button"
      aria-label={note.title}
      onClick={(event) => onOpen(note.path, event)}
      className={cn(
        'mb-1 block w-full cursor-default rounded-xl bg-surface-hover/60 text-left transition-colors duration-150 ease-swift hover:bg-surface-hover active:bg-surface-active',
        touch ? 'px-3.5 py-3 text-sm leading-5' : 'px-3 py-2 text-xs leading-4',
      )}
    >
      <span className="line-clamp-3 text-text-secondary">{note.preview}</span>
    </button>
  )
}

function NoteRow({ note, onOpen, touch }: NoteButtonProps): ReactElement {
  return (
    <button
      type="button"
      onClick={(event) => onOpen(note.path, event)}
      className={cn(
        'flex w-full cursor-default items-center gap-2 rounded-lg text-left text-text-secondary transition-colors duration-100 hover:bg-surface-hover hover:text-text active:bg-surface-active',
        touch ? '-mx-1 min-h-11 px-1 text-sm' : 'px-3 py-1 text-xs leading-5',
      )}
    >
      <Note aria-hidden className={cn('shrink-0 text-text-muted', touch ? 'size-4' : 'size-3.5')} />
      <span className="min-w-0 flex-1 truncate">{note.title}</span>
    </button>
  )
}
