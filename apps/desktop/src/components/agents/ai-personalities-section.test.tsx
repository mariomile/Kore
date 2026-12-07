import { render } from 'vitest-browser-react'
import { userEvent } from 'vitest/browser'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { beforeEach, describe, expect, it, vi } from 'vitest'
import type { ReactNode } from 'react'
import type { Settings } from '@kore/core'
import { RouterProvider, useRouter } from '@/routing/router'
import { AgentKnowledgeSection } from './agent-knowledge-section'
import { AiPersonalitiesSection } from './ai-personalities-section'

const listAgentProfiles = vi.hoisted(() => vi.fn())
const createAgentProfile = vi.hoisted(() => vi.fn())
const ensureUserMemoryNote = vi.hoisted(() => vi.fn(async () => {}))
const deleteNote = vi.hoisted(() => vi.fn(async () => {}))
vi.mock('@kore/core', async (importOriginal) => ({
  ...(await importOriginal<typeof import('@kore/core')>()),
  listAgentProfiles,
  createAgentProfile,
  ensureUserMemoryNote,
  deleteNote,
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/g', name: 'g', generation: 7 } }),
}))
const settingsState = vi.hoisted(() => ({
  activeAgentProfile: null as string | null,
  aiProviders: [] as { id: string; provider: string }[],
}))
const updatedSettings = vi.hoisted(() => [] as Partial<Settings>[])
vi.mock('@/providers/settings-provider', () => ({
  useSettings: () => ({
    settings: {
      activeAgentProfile: settingsState.activeAgentProfile,
      aiProviders: settingsState.aiProviders,
    },
    updateSettings: (patch: Partial<Settings>) => {
      updatedSettings.push(patch)
    },
  }),
}))

const RILEY = {
  slug: 'riley',
  name: 'Riley',
  provider: 'codex-cli',
  model: null,
  soulPath: 'agents/riley/soul.md',
  memoryPath: 'agents/riley/memory.md',
}

function RouteProbe(): ReactNode {
  const { route } = useRouter()
  return <output data-testid="route">{JSON.stringify(route)}</output>
}

function renderWith(section: ReactNode) {
  const client = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  return render(
    <QueryClientProvider client={client}>
      <RouterProvider>
        {section}
        <RouteProbe />
      </RouterProvider>
    </QueryClientProvider>,
  )
}

beforeEach(() => {
  localStorage.clear()
  settingsState.activeAgentProfile = null
  settingsState.aiProviders = []
  updatedSettings.length = 0
  listAgentProfiles.mockReset().mockResolvedValue([RILEY])
  createAgentProfile.mockReset()
  ensureUserMemoryNote.mockClear()
  deleteNote.mockClear()
})

describe('AiPersonalitiesSection', () => {
  it('lists personalities with their provider pin and the plain assistant active', async () => {
    const view = await renderWith(<AiPersonalitiesSection />)
    await expect.element(view.getByText('Riley', { exact: true })).toBeVisible()
    await expect.element(view.getByText(/agents\/riley · Codex/)).toBeVisible()
    await expect
      .element(view.getByRole('button', { name: /Plain assistant/ }))
      .toHaveAttribute('aria-pressed', 'true')
    await view.unmount()
  })

  it('Use activates the personality and steers chat to its configured provider', async () => {
    settingsState.aiProviders = [{ id: 'p1', provider: 'codex-cli' }]
    const view = await renderWith(<AiPersonalitiesSection />)
    await view.getByRole('button', { name: 'Use' }).click()
    expect(updatedSettings).toContainEqual({ activeAgentProfile: 'riley' })
    expect(updatedSettings).toContainEqual({
      chatModelSelection: { configId: 'p1', modelId: 'default' },
    })
    await view.unmount()
  })

  it('creates a personality and opens its soul for editing', async () => {
    createAgentProfile.mockResolvedValue({ ...RILEY, slug: 'coach', name: 'Coach' })
    const view = await renderWith(<AiPersonalitiesSection />)
    await view.getByRole('button', { name: 'New personality' }).click()
    await userEvent.type(view.getByLabelText('Personality name'), 'Coach')
    await view.getByRole('button', { name: 'Create personality' }).click()
    expect(createAgentProfile).toHaveBeenCalledWith({
      name: 'Coach',
      provider: null,
      generation: 7,
    })
    await expect
      .element(view.getByTestId('route'))
      .toHaveTextContent('"path":"agents/riley/soul.md"')
    await view.unmount()
  })

  it('deleting a personality trashes both files and clears the active slug', async () => {
    settingsState.activeAgentProfile = 'riley'
    const view = await renderWith(<AiPersonalitiesSection />)
    await view.getByRole('button', { name: 'Delete Riley' }).click()
    expect(deleteNote).toHaveBeenCalledWith('agents/riley/soul.md', 7)
    expect(deleteNote).toHaveBeenCalledWith('agents/riley/memory.md', 7)
    expect(updatedSettings).toContainEqual({ activeAgentProfile: null })
    await view.unmount()
  })
})

describe('AgentKnowledgeSection', () => {
  it('About you seeds and opens the profile; Memory opens the memory screen', async () => {
    const view = await renderWith(<AgentKnowledgeSection />)
    await view.getByRole('button', { name: /About you/ }).click()
    expect(ensureUserMemoryNote).toHaveBeenCalledWith(7)
    await expect.element(view.getByTestId('route')).toHaveTextContent('"path":"agents/user.md"')
    await view.getByRole('button', { name: /^Memory/ }).click()
    await expect.element(view.getByTestId('route')).toHaveTextContent('"kind":"memory"')
    await view.unmount()
  })
})
