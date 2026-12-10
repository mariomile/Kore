import { cleanup, render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { useState, type ReactElement, type ReactNode } from 'react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import type { InkedSitting } from '@kore/core'
import { RouterProvider, useRouter } from '@/routing/router'
import '@/test-utils/locator'
import { AwayCard } from './away-card'

/** Agent ink's digest over today: what agents did since you last worked. */

const now = Date.now()
function sitting(id: string, name: string, kind: 'added' | 'modified'): InkedSitting {
  return {
    id,
    author: { kind: 'agent', name },
    startMs: now - 30 * 60_000,
    endMs: now - 20 * 60_000,
    commits: [id],
    notes: [{ path: `notes/${id}.md`, kind, commit: id }],
  }
}

const ink = vi.hoisted(() => ({ away: [] as InkedSitting[] }))
const kept = vi.hoisted(() => ({ ids: [] as string[] }))

vi.mock('@/hooks/use-agent-ink', () => ({ useAgentInk: () => ink }))
vi.mock('@/lib/agent-ink-kept', () => ({
  keepAgentRuns: (ids: string[]) => {
    kept.ids.push(...ids)
  },
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'g', generation: 1 } }),
}))
vi.mock('@/providers/settings-provider', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@/providers/settings-provider')>()),
  useSettings: () => ({ settings: { timeFormat: '24h', dateFormat: 'mdy' } }),
}))

afterEach(async () => {
  await cleanup()
  ink.away = []
  kept.ids = []
})

function RouteProbe(): ReactElement {
  return <output data-testid="route">{useRouter().route.kind}</output>
}

function Providers({ children }: { children: ReactNode }): ReactElement {
  const [client] = useState(() => new QueryClient())
  return (
    <QueryClientProvider client={client}>
      <RouterProvider initialRoute={{ kind: 'today' }}>
        {children}
        <RouteProbe />
      </RouterProvider>
    </QueryClientProvider>
  )
}

describe('AwayCard', () => {
  it('shows nothing when no agent worked since', async () => {
    render(<AwayCard />, { wrapper: Providers })
    await expect.element(page.getByTestId('route')).toBeInTheDocument()
    expect(document.querySelector('[aria-label="While you were away"]')).toBeNull()
  })

  it('sums the runs per agent, keeps them all, and opens Activity', async () => {
    ink.away = [sitting('a', 'Claude Code', 'modified'), sitting('b', 'Grok', 'added')]
    render(<AwayCard />, { wrapper: Providers })
    await expect
      .element(page.getByText('Claude Code edited 1 note. Grok added 1 note.'))
      .toBeVisible()
    // Undo belongs to a single run; two runs go through Activity.
    expect(page.getByRole('button', { name: 'Undo' }).query()).toBeNull()
    await userEvent.click(page.getByRole('button', { name: 'Keep' }))
    expect(kept.ids).toEqual(['a', 'b'])
    await userEvent.click(page.getByRole('button', { name: 'See changes' }))
    await expect.element(page.getByTestId('route')).toHaveTextContent('activity')
  })

  it('offers Undo for a single run', async () => {
    ink.away = [sitting('a', 'Claude Code', 'modified')]
    render(<AwayCard />, { wrapper: Providers })
    await userEvent.click(page.getByRole('button', { name: 'Undo' }))
    await expect.element(page.getByRole('dialog')).toBeVisible()
  })
})
