import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import { useEffect } from 'react'
import { setBridge } from '@kore/core'
import { formatDayLabel, todayIso } from '@/lib/dates'
import { createDayWindow, neighborDate } from '@/lib/day-window'
import { RouterProvider, useRouter, type NavigateOptions } from '@/routing/router'
import type { Route } from '@/routing/route'
import { fireEvent } from '@/test-utils/fire-event'
import '@/test-utils/locator'
import { DailyStream } from './daily-stream'
import { act } from '@/test-utils/act'

/**
 * The stream's arrival-focus contract: every fresh arrival autofocuses the
 * target day, and only a capture arrival — `navigate(..., { focusEditor:
 * true })`, i.e. ⌘D or the sidebar's Daily notes row — asks for the caret at
 * the *end* of the day's content (append semantics, mobile double-tap
 * parity). NotePane is replaced by a probe that just reports the focus props
 * it was handed; the real mount-and-focus mechanics live in NotePane.
 *
 * Each test navigates *before* the target row exists and only then lets
 * virtua render it, mirroring the real sequence (the arrival's imperative
 * scroll is what brings the day's row into range, and the row reads its
 * focus assignment as it mounts).
 */

/**
 * Focus/selection calls the probe's registered handles receive, as
 * `"<method>:<date>[:<arg>]"` — hoisted so the NotePane mock factory can
 * reach it.
 */
const focusLog = vi.hoisted(() => ({ calls: [] as string[] }))

/** The stream's cross-day arrow handler, as the probe panes were handed it. */
const exitBoundary = vi.hoisted(() => ({
  handler: null as ((date: string, direction: 'up' | 'down') => boolean) | null,
}))

vi.mock('@/components/note-pane', () => ({
  NotePane: ({
    dailyDate,
    autoFocus = false,
    autoFocusSelection = 'start',
    registerHandle,
    onExitBoundary,
  }: {
    dailyDate?: string
    autoFocus?: boolean
    autoFocusSelection?: 'start' | 'end'
    onExitBoundary?: (date: string, direction: 'up' | 'down') => boolean
    registerHandle?: (
      date: string,
      handle: import('@/editor/note-editor').NoteEditorHandle | null,
    ) => void
  }) => {
    exitBoundary.handler = onExitBoundary ?? null
    // Register a recording handle like the real pane's mounted editor would,
    // so the stream's imperative focus paths (heading click, cross-day arrow
    // navigation) are observable.
    useEffect(() => {
      if (dailyDate === undefined || registerHandle === undefined) {
        return
      }
      registerHandle(dailyDate, {
        getMarkdown: () => '',
        setMarkdown: () => {},
        insertMarkdown: () => {},
        focus: () => {
          focusLog.calls.push(`focus:${dailyDate}`)
        },
        setSelection: (position: 'start' | 'end') => {
          focusLog.calls.push(`setSelection:${dailyDate}:${position}`)
        },
        getSelectedText: () => '',
        openSelectionMenu: () => {},
        startPendingReplacement: () => false,
        appendPendingReplacementText: () => {},
        acceptPendingReplacement: () => {},
        discardPendingReplacement: () => {},
        findNext: () => {},
        findPrevious: () => {},
        undo: () => {},
        redo: () => {},
      })
      return () => registerHandle(dailyDate, null)
    }, [dailyDate, registerHandle])
    return (
      <div
        data-testid="pane-probe"
        data-date={dailyDate}
        data-autofocus={String(autoFocus)}
        data-selection={autoFocusSelection}
      />
    )
  },
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'g', generation: 1 }, indexing: false }),
}))
vi.mock('@/providers/settings-provider', () => ({
  // The stream reads the pane model to decide whether an arrival may take the
  // caret, and that module's graph reaches back into this one's query key.
  SETTINGS_QUERY_KEY: ['settings'] as const,
  useSettings: () => ({
    settings: { dateFormat: 'mdy' },
    updateSettings: async () => {},
    updateSettingsWith: () => {},
  }),
}))

// Reads never resolve: a day that is not running its editor stays an empty
// static placeholder, so every probe on the page is a day the stream chose
// to run live.
setBridge({
  invoke: () => new Promise(() => {}),
  listen: async () => () => {},
})

beforeEach(() => {
  focusLog.calls.length = 0
})

type Navigate = (route: Route, options?: NavigateOptions) => void

function NavigateProbe({ onReady }: { onReady: (navigate: Navigate) => void }): null {
  const { navigate } = useRouter()
  useEffect(() => {
    onReady(navigate)
  }, [navigate, onReady])
  return null
}

async function renderStream() {
  let navigate: Navigate = () => {
    throw new Error('navigate not ready')
  }
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  const view = await render(
    <QueryClientProvider client={client}>
      <div style={{ height: 800 }}>
        <RouterProvider initialRoute={{ kind: 'today' }}>
          <DailyStream target={{ kind: 'today' }} />
          <NavigateProbe
            onReady={(run) => {
              navigate = run
            }}
          />
        </RouterProvider>
      </div>
    </QueryClientProvider>,
  )
  const paneFor = (date: string) => page.locate(`[data-testid="pane-probe"][data-date="${date}"]`)
  return {
    view,
    navigate: (route: Route, options?: NavigateOptions) => navigate(route, options),
    anchored: (date: string) => expect.element(paneFor(date)).toBeInTheDocument(),
    paneFor,
  }
}

describe('DailyStream arrival focus', () => {
  it('a capture arrival (focusEditor) focuses today with the caret at the end', async () => {
    const today = todayIso()
    const { view, navigate, anchored, paneFor } = await renderStream()

    await act(() => navigate({ kind: 'today' }, { focusEditor: true }))
    await anchored(today)

    const pane = paneFor(today)
    await expect.element(pane).toHaveAttribute('data-autofocus', 'true')
    await expect.element(pane).toHaveAttribute('data-selection', 'end')
    await view.unmount()
  })

  it('clicking a day’s date heading focuses that day’s note at its start', async () => {
    const today = todayIso()
    const yesterday = neighborDate(createDayWindow(today), today, -1)
    expect(yesterday).not.toBeNull()
    const { view, anchored, paneFor } = await renderStream()
    await anchored(today)
    const heading = page.getByRole('heading', { name: formatDayLabel(yesterday!, 'mdy') })
    await expect.element(heading).toBeInTheDocument()
    expect(paneFor(yesterday!).query()).toBeNull()
    focusLog.calls.length = 0

    fireEvent.click(heading.element())

    await anchored(yesterday!)
    await vi.waitFor(() =>
      expect(focusLog.calls).toEqual([`focus:${yesterday}`, `setSelection:${yesterday}:start`]),
    )
    await view.unmount()
  })

  it('ArrowUp into a static day on screen focuses it without scrolling', async () => {
    const today = todayIso()
    const yesterday = neighborDate(createDayWindow(today), today, -1)
    expect(yesterday).not.toBeNull()
    const { view, anchored, paneFor } = await renderStream()
    await anchored(today)
    const heading = page.getByRole('heading', { name: formatDayLabel(yesterday!, 'mdy') })
    await expect.element(heading).toBeInTheDocument()
    expect(paneFor(yesterday!).query()).toBeNull()
    const stream = page.getByTestId('daily-stream').element()
    const todayRow = paneFor(today).element().closest('section')!
    const todayTop = todayRow.getBoundingClientRect().top
    focusLog.calls.length = 0

    let handled: boolean | undefined
    await act(() => {
      handled = exitBoundary.handler?.(today, 'up')
    })
    expect(handled).toBe(true)

    await anchored(yesterday!)
    await vi.waitFor(() =>
      expect(focusLog.calls).toEqual([`focus:${yesterday}`, `setSelection:${yesterday}:end`]),
    )
    // Aligning yesterday's end to the viewport bottom would push today down
    // by most of a viewport; mounting in place leaves it where it was.
    expect(Math.abs(todayRow.getBoundingClientRect().top - todayTop)).toBeLessThan(
      stream.clientHeight / 4,
    )
    await view.unmount()
  })

  it('a heading click focuses even while a selection stands elsewhere', async () => {
    // The heading is unselectable chrome (`user-select: none`), so mousedown
    // on it leaves an editor selection uncollapsed — the click must still
    // focus rather than treating the stale selection as a copy gesture.
    const today = todayIso()
    const { view, anchored, paneFor } = await renderStream()
    await anchored(today)
    focusLog.calls.length = 0

    const heading = paneFor(today).element().closest('section')?.querySelector('h2')
    expect(heading).not.toBeNull()
    const range = document.createRange()
    range.selectNodeContents(heading!)
    const selection = window.getSelection()
    selection?.removeAllRanges()
    selection?.addRange(range)
    fireEvent.click(heading!)

    expect(focusLog.calls).toEqual([`focus:${today}`, `setSelection:${today}:start`])
    selection?.removeAllRanges()
    await view.unmount()
  })

  it('an ordinary arrival keeps the default start-of-note focus', async () => {
    const today = todayIso()
    const { view, navigate, anchored, paneFor } = await renderStream()

    // A capture arrival first, so the follow-up proves the append intent is
    // one-shot rather than sticky.
    await act(() => navigate({ kind: 'today' }, { focusEditor: true }))
    await act(() => navigate({ kind: 'today' }))
    await anchored(today)

    const pane = paneFor(today)
    await expect.element(pane).toHaveAttribute('data-autofocus', 'true')
    await expect.element(pane).toHaveAttribute('data-selection', 'start')
    await view.unmount()
  })
})
