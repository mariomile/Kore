import { useCallback, useLayoutEffect, useRef, useState, type ReactElement } from 'react'
import { dailyPath } from '@kore/core'
import { DailyDatePill } from '@/components/daily-date-pill'
import { DailyDayHeading } from '@/components/daily-day-heading'
import { CONTENT_GUTTER, type DailyStreamProps } from '@/components/daily-stream'
import { NotePane } from '@/components/note-pane'
import { ScrollVeil } from '@/components/scroll-veil'
import type { NoteEditorHandle } from '@/editor/note-editor'
import { useToday } from '@/lib/use-today'
import { usePaneIsActive } from '@/providers/panes-provider'
import { useRouter } from '@/routing/router'
import { ScrollRestored } from '@/routing/scroll-restore'

/** Where the caret lands when the routed day's editor arrives. */
interface FocusRequest {
  date: string
  selection: 'start' | 'end'
}

/**
 * The daily notes one day at a time (the `page` daily layout): the routed
 * day alone, as an ordinary note with the stream's date subject over it, and
 * the floating ‹ date › pill to move between days. One editor and no
 * virtualizer, so scrolling a day costs what scrolling any note costs; the
 * continuous {@link DailyStream} stays a setting away. The day fills the pane
 * the way {@link SingleNoteView} does (`min-h-full` and a growing editor), so
 * a short day has nothing to scroll and a click below its text lands in it.
 */
export function DailyPage({ target }: DailyStreamProps): ReactElement {
  const { arrivalSeq, arrivalFocusEditor, entryId, savedScroll } = useRouter()
  const today = useToday()
  // The `today` route latches the day at each arrival: midnight passing
  // while the page is open is not a navigation, and must not swap the note
  // out from under the caret. The next arrival (⌘D) reads the new day.
  const [arrival, setArrival] = useState({ arrivalSeq, entryId, today })
  if (arrival.arrivalSeq !== arrivalSeq || arrival.entryId !== entryId) {
    setArrival({ arrivalSeq, entryId, today })
  }
  const date = target.kind === 'today' ? arrival.today : target.date
  const [scrollElement, setScrollElement] = useState<HTMLDivElement | null>(null)

  // Read at arrival time, not reacted to, as in the stream: a later flag
  // clear or pane activation must not refocus a day nobody navigated to.
  const paneIsActive = usePaneIsActive()
  const latest = useRef({ date, arrivalFocusEditor, paneIsActive })
  useLayoutEffect(() => {
    latest.current = { date, arrivalFocusEditor, paneIsActive }
  }, [date, arrivalFocusEditor, paneIsActive])

  const mounted = useRef<{ date: string; handle: NoteEditorHandle } | null>(null)
  const focusRequest = useRef<FocusRequest | null>(null)

  const focusDay = useCallback((handle: NoteEditorHandle, request: FocusRequest) => {
    handle.focus()
    handle.setSelection(request.selection)
  }, [])

  // The day's editor mounts lazily, so an arrival's focus waits here for it.
  const registerHandle = useCallback(
    (handleDate: string, handle: NoteEditorHandle | null) => {
      if (handle === null) {
        if (mounted.current?.date === handleDate) {
          mounted.current = null
        }
        return
      }
      mounted.current = { date: handleDate, handle }
      const request = focusRequest.current
      if (request?.date === handleDate) {
        focusRequest.current = null
        focusDay(handle, request)
      }
    },
    [focusDay],
  )

  // Every explicit arrival focuses the day: capture arrivals (⌘D) at the end
  // of its content, the rest at its start. A back/forward arrival restores
  // the reader's place instead, and only the active pane takes the caret.
  useLayoutEffect(() => {
    const { date: arrived, arrivalFocusEditor: atEnd, paneIsActive: active } = latest.current
    focusRequest.current = null
    if (!active || savedScroll() !== null) {
      return
    }
    const request: FocusRequest = { date: arrived, selection: atEnd ? 'end' : 'start' }
    const current = mounted.current
    if (current?.date === arrived) {
      focusDay(current.handle, request)
      return
    }
    focusRequest.current = request
  }, [arrivalSeq, entryId, savedScroll, focusDay])

  const focusStart = useCallback(() => {
    const current = mounted.current
    if (current !== null) {
      focusDay(current.handle, { date: current.date, selection: 'start' })
    }
  }, [focusDay])

  return (
    <div className="relative h-full">
      <ScrollRestored elementRef={setScrollElement} className="h-full overflow-auto">
        {/* An explicit press picks its own caret; a focus still waiting for
          the editor must not take it back. */}
        <section
          data-testid="daily-page"
          // In a narrow pane the date pill would sit on the heading: the
          // day drops below it.
          className="flex min-h-full flex-col py-8 @max-[46rem]/pane:pt-16"
          onPointerDownCapture={() => {
            focusRequest.current = null
          }}
        >
          <DailyDayHeading
            date={date}
            isToday={date === today}
            gutterClassName={CONTENT_GUTTER}
            onClick={focusStart}
          />
          {/* The day is always live, so it skips the stream's static
            drawing and runs its editor like any open note. */}
          <NotePane
            key={date}
            path={dailyPath(date)}
            dailyDate={date}
            registerHandle={registerHandle}
            lazy
            className="flex grow flex-col"
            gutterClassName={CONTENT_GUTTER}
            editorClassName="grow"
          />
        </section>
      </ScrollRestored>
      <ScrollVeil scrollElement={scrollElement} />
      <div className="clear-pane-corner pointer-events-none absolute right-5 top-3 z-10">
        <DailyDatePill />
      </div>
    </div>
  )
}
