import { cleanup, render } from 'vitest-browser-react'
import { page, userEvent } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { useState, type ReactElement, type ReactNode } from 'react'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import type { InkedSitting } from '@kore/core'
import { ownerLastWrote } from '@/lib/owner-last-wrote'
import { RouterProvider, useRouter } from '@/routing/router'
import '@/test-utils/locator'
import { AwayCard } from './away-card'

/** Agent ink's digest over today: what agents did since you last worked. */

const now = Date.now()
function sitting(
  id: string,
  name: string,
  kind: 'added' | 'modified',
  path = `notes/${id}.md`,
): InkedSitting {
  return {
    id,
    author: { kind: 'agent', name },
    startMs: now - 30 * 60_000,
    endMs: now - 20 * 60_000,
    commits: [id],
    notes: [{ path, kind, commit: id }],
  }
}

const ink = vi.hoisted(() => ({ sittings: [] as InkedSitting[], ownerCommitMs: 0 }))
const kept = vi.hoisted(() => ({ ids: [] as string[] }))

vi.mock('@/hooks/use-agent-ink', () => ({ useAgentInk: () => ink }))
vi.mock('@/hooks/use-memory-kit', () => ({ useMemoryKitFolder: () => 'System' }))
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

// Another file in the same browser may have saved a note: start from no write.
beforeEach(() => {
  localStorage.removeItem('kore.agentInk.ownerLastWrote')
  ownerLastWrote.set(null)
})

afterEach(async () => {
  await cleanup()
  ink.sittings = []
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
    ink.sittings = [sitting('a', 'Claude Code', 'modified'), sitting('b', 'Grok', 'added')]
    render(<AwayCard />, { wrapper: Providers })
    await expect
      .element(page.getByText('Claude Code edited 1 note. Grok added 1 note.'))
      .toBeVisible()
    await userEvent.click(page.getByRole('button', { name: 'Keep' }))
    expect(kept.ids).toEqual(['a', 'b'])
    await userEvent.click(page.getByRole('button', { name: 'See changes' }))
    await expect.element(page.getByTestId('route')).toHaveTextContent('activity')
  })

  it('undoes every run of one agent', async () => {
    ink.sittings = [sitting('a', 'Claude Code', 'modified'), sitting('b', 'Claude Code', 'added')]
    render(<AwayCard />, { wrapper: Providers })
    await userEvent.click(page.getByRole('button', { name: 'Undo' }))
    await expect.element(page.getByRole('dialog')).toHaveTextContent('Undo Claude Code’s changes?')
    await expect.element(page.getByRole('dialog')).toHaveTextContent('puts back 2 notes')
  })

  it('asks which agent to undo when several worked', async () => {
    ink.sittings = [sitting('a', 'Claude Code', 'modified'), sitting('b', 'Grok', 'added')]
    render(<AwayCard />, { wrapper: Providers })
    await userEvent.click(page.getByRole('button', { name: 'Undo' }))
    await userEvent.click(page.getByRole('menuitem', { name: 'Grok' }))
    await expect.element(page.getByRole('dialog')).toHaveTextContent('Undo Grok’s changes?')
  })

  it('counts from the last write in Kore and leaves the memory kit out', async () => {
    ink.sittings = [
      sitting('a', 'Claude Code', 'modified'),
      sitting('b', 'Grok', 'modified', 'System/memory/agents/grok.md'),
    ]
    render(<AwayCard />, { wrapper: Providers })
    await expect.element(page.getByText('Claude Code edited 1 note.')).toBeVisible()
    await cleanup()
    // A write after the runs started: nothing is news any more.
    ownerLastWrote.set(now - 10 * 60_000)
    render(<AwayCard />, { wrapper: Providers })
    await expect.element(page.getByTestId('route')).toBeInTheDocument()
    expect(document.querySelector('[aria-label="While you were away"]')).toBeNull()
  })
})
