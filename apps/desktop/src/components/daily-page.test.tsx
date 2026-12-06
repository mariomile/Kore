import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { cleanup, render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { useState, type ReactElement, type ReactNode } from 'react'
import { setBridge } from '@kore/core'
import { RouterProvider } from '@/routing/router'
import { addDaysIso, formatDayLabel, todayIso } from '@/lib/dates'
import '@/test-utils/locator'
import { DailyPage } from './daily-page'

/** The one-day daily layout draws the routed day alone, never its neighbours. */

vi.mock('@/editor/note-editor', () => ({
  NoteEditor: () => <div data-testid="fake-editor" />,
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({
    graph: { root: '/g', name: 'g', generation: 1 },
    indexing: false,
  }),
}))
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: {
      dateFormat: 'mdy',
      editorMarkdownSyntax: 'hide',
      editorSpellCheck: true,
      aiProviders: [],
      defaultAiProviderId: null,
      chatSystemPrompt: '',
      aiPrompts: [],
    },
    updateSettings: async () => {},
    updateSettingsWith: () => {},
  }),
}))

setBridge({
  invoke: () => new Promise(() => {}),
  listen: async () => () => {},
})

afterEach(async () => {
  await cleanup()
})

function PageProviders({ children }: { children: ReactNode }): ReactElement {
  const [client] = useState(
    () => new QueryClient({ defaultOptions: { queries: { retry: false } } }),
  )
  return (
    <QueryClientProvider client={client}>
      <RouterProvider initialRoute={{ kind: 'today' }}>
        <div style={{ height: 800 }}>{children}</div>
      </RouterProvider>
    </QueryClientProvider>
  )
}

describe('DailyPage', () => {
  it('shows only the routed day', async () => {
    const today = todayIso()
    await render(
      <PageProviders>
        <DailyPage target={{ kind: 'today' }} />
      </PageProviders>,
    )
    await expect.element(page.getByText(formatDayLabel(today, 'mdy'))).toBeVisible()
    await expect
      .element(page.getByText(formatDayLabel(addDaysIso(today, -1), 'mdy')))
      .not.toBeInTheDocument()
    await expect
      .element(page.getByText(formatDayLabel(addDaysIso(today, 1), 'mdy')))
      .not.toBeInTheDocument()
  })

  it('does not scroll while the day fits the pane', async () => {
    await render(
      <PageProviders>
        <div style={{ height: 400 }}>
          <DailyPage target={{ kind: 'today' }} />
        </div>
      </PageProviders>,
    )
    const day = page.getByTestId('daily-page')
    await expect.element(day).toBeVisible()
    const scroller = day.element().parentElement as HTMLElement
    // The day stretches to the pane and stops there: a short day must not
    // leave the page a few rows taller than its window.
    expect(scroller.scrollHeight).toBe(scroller.clientHeight)
  })
})
