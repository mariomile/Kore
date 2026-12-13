import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { cleanup, render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useState, type ReactElement, type ReactNode } from 'react'
import type { DayDigest } from '@kore/core'
import { addDaysIso, todayIso } from '@/lib/dates'
import { RouterProvider, useRouter } from '@/routing/router'
import '@/test-utils/locator'
import { pinch } from '@/test-utils/pinch'
import { MonthZoom } from './month-zoom'

/** The daily page zoomed out to its month: tiles, opening a day, leaving. */

const today = todayIso()
// A day in today's month that is not today, so opening it moves the route.
const otherDay = today.endsWith('-01') ? addDaysIso(today, 1) : addDaysIso(today, -1)

const digests = new Map<string, DayDigest>([
  [
    otherDay,
    {
      date: otherDay,
      preview: 'Shipped the importer',
      tasksDone: 2,
      tasksTotal: 3,
      tasksDue: 0,
      notesMade: 1,
    },
  ],
])

vi.mock('@/hooks/use-day-digests', () => ({ useDayDigests: () => digests }))
vi.mock('@/providers/settings-provider', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/providers/settings-provider')>()),
  useSettings: () => ({ settings: { dateFormat: 'mdy', weekStartDay: 'monday' } }),
}))

// The stage below is 1200 wide; the default 900px viewport would leave the
// weekend columns off screen, where a pinch's elementFromPoint finds no tile
// (the pinch test failed whenever "yesterday" fell on a Saturday or Sunday).
beforeEach(async () => {
  await page.viewport(1200, 900)
})

afterEach(async () => {
  await cleanup()
})

function RouteProbe(): ReactElement {
  const { route } = useRouter()
  return <output data-testid="route">{route.kind === 'daily' ? route.date : route.kind}</output>
}

function Providers({ children }: { children: ReactNode }): ReactElement {
  const [client] = useState(() => new QueryClient())
  return (
    <QueryClientProvider client={client}>
      <RouterProvider initialRoute={{ kind: 'today' }}>
        <div style={{ position: 'relative', height: 900, width: 1200 }}>{children}</div>
        <RouteProbe />
      </RouterProvider>
    </QueryClientProvider>
  )
}

function renderZoom(): { onClose: ReturnType<typeof vi.fn> } {
  const onClose = vi.fn()
  render(<MonthZoom onClose={onClose} />, { wrapper: Providers })
  return { onClose }
}

function tile(date: string): HTMLElement {
  return document.querySelector<HTMLElement>(`[data-day="${CSS.escape(date)}"]`)!
}

describe('MonthZoom', () => {
  it("shows each day's digest and marks today", async () => {
    renderZoom()
    await expect.element(page.getByText('Shipped the importer')).toBeVisible()
    await expect.element(page.getByText('2 done')).toBeVisible()
    await expect.element(page.getByText('1 open')).toBeVisible()
    expect(tile(today).getAttribute('aria-current')).toBe('date')
  })

  it('opens a clicked day and closes', async () => {
    const { onClose } = renderZoom()
    await expect.element(page.getByText('Shipped the importer')).toBeVisible()
    await userEvent.click(tile(otherDay))
    await expect.element(page.getByTestId('route')).toHaveTextContent(otherDay)
    expect(onClose).toHaveBeenCalledOnce()
  })

  it('opens the day a pinch opens over', async () => {
    const { onClose } = renderZoom()
    await expect.element(page.getByText('Shipped the importer')).toBeVisible()
    const box = tile(otherDay).getBoundingClientRect()
    pinch(tile(otherDay), 'out', {
      clientX: box.left + box.width / 2,
      clientY: box.top + box.height / 2,
    })
    await expect.element(page.getByTestId('route')).toHaveTextContent(otherDay)
    expect(onClose).toHaveBeenCalledOnce()
  })

  it('goes back to the day on Escape', async () => {
    const { onClose } = renderZoom()
    await expect.element(page.getByText('Shipped the importer')).toBeVisible()
    await userEvent.keyboard('{Escape}')
    expect(onClose).toHaveBeenCalledOnce()
  })
})
