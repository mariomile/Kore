import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '@kore/core'
import { AgentsSection } from './agents-section'

// The flag stays statically true here; the off-macOS test lives in
// `agents-section-non-macos.test.tsx`.
vi.mock('@/lib/platform', () => ({ isMacosDesktop: true, isNativeShell: () => true }))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/vaults/marioverse', name: 'marioverse', generation: 1 } }),
}))
const navigate = vi.fn()
vi.mock('@/routing/router', () => ({ useRouter: () => ({ navigate }) }))
const opened: string[] = []
vi.mock('@tauri-apps/plugin-opener', () => ({
  openUrl: async (url: string) => {
    opened.push(url)
  },
}))

const WORKER = 'https://kore-cloud.mario.workers.dev'
let agents: {
  id: string
  name: string
  access: 'read' | 'write'
  createdAt: string
  host?: string
}[]

async function fakeFetch(input: RequestInfo | URL, init?: RequestInit): Promise<Response> {
  const url = new URL(String(input))
  if (url.pathname === '/agents') {
    return Response.json({ agents })
  }
  if (url.pathname.startsWith('/agents/') && init?.method === 'DELETE') {
    agents = agents.filter((agent) => `/agents/${agent.id}` !== url.pathname)
    return new Response(null, { status: 204 })
  }
  return new Response('not found', { status: 404 })
}
vi.mock('@/lib/provider-fetch', () => ({ providerFetch: fakeFetch }))

function installBridge(cloud: boolean): void {
  setBridge({
    invoke: async (command, args) => {
      switch (command) {
        case 'secret_get':
          return cloud && (args as { name: string }).name === 'kore-cloud'
            ? JSON.stringify({
                url: WORKER,
                ownerKey: 'owner-key-owner-key-owner-key-1',
                accountId: 'abc',
                workerName: 'kore-cloud',
                vaultRoot: '/vaults/marioverse',
              })
            : null
        case 'skill_status':
          return {
            skillsRoot: '/s',
            cliPath: '/Applications/Kore.app/Contents/MacOS/kore',
            skills: [],
          }
        case 'mcp_client_servers':
          return []
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    listen: async () => () => {},
  })
}

async function renderSection(): Promise<void> {
  await render(
    <QueryClientProvider
      client={new QueryClient({ defaultOptions: { queries: { retry: false } } })}
    >
      <AgentsSection />
    </QueryClientProvider>,
  )
}

beforeEach(() => {
  agents = []
  opened.length = 0
})

afterEach(() => {
  setBridge(null)
  navigate.mockReset()
})

describe('AgentsSection', () => {
  it('shows one card per agent, each with one Connect', async () => {
    installBridge(true)
    await renderSection()
    for (const name of ['Claude', 'ChatGPT', 'Grok', 'Apps on this Mac']) {
      await expect
        .element(page.getByRole('group', { name }).getByRole('button', { name: 'Connect' }))
        .toBeVisible()
    }
    await expect.element(page.getByText(/work even when this Mac is off/)).toBeVisible()
  })

  it('walks through adding Kore to ChatGPT and says when it connected', async () => {
    installBridge(true)
    await renderSection()
    await page.getByRole('group', { name: 'ChatGPT' }).getByRole('button').click()

    const dialog = page.getByRole('dialog', { name: 'Add Kore to ChatGPT' })
    await expect.element(dialog.getByRole('button', { name: 'Copy link' })).toBeVisible()
    await expect.element(dialog.getByText(/Add custom MCP server/)).toBeVisible()
    await dialog.getByRole('button', { name: 'Open ChatGPT' }).click()
    expect(opened).toEqual(['https://chatgpt.com/plugins'])
    await expect.element(dialog.getByRole('button', { name: 'Copy key' })).toBeVisible()
    await expect.element(dialog.getByText('Waiting for ChatGPT to connect…')).toBeVisible()

    // Approved on Kore Cloud's consent page: the dialog notices by itself.
    agents = [{ id: 'a1', name: 'ChatGPT', access: 'write', createdAt: '2026-12-01T00:00:00Z' }]
    await expect
      .element(dialog.getByText('ChatGPT can use your notes now.'), { timeout: 6000 })
      .toBeVisible()
  })

  it('lists connected agents with their logo and disconnects one', async () => {
    agents = [
      { id: 'c1', name: 'Claude', access: 'write', createdAt: '2026-12-01T00:00:00Z' },
      { id: 'g1', name: 'Grok', access: 'read', createdAt: '2026-12-01T00:00:00Z' },
    ]
    installBridge(true)
    await renderSection()
    await expect
      .element(page.getByRole('group', { name: 'Claude' }).getByText('Connected'))
      .toBeVisible()
    await expect.element(page.getByText('Reads your notes')).toBeVisible()
    await page.getByRole('button', { name: 'Disconnect Grok' }).click()
    await expect
      .element(page.getByRole('group', { name: 'Grok' }).getByRole('button', { name: 'Connect' }))
      .toBeVisible()
  })

  it('knows an agent by the site it signed in from, whatever it was named', async () => {
    agents = [
      {
        id: 'w1',
        name: 'Work assistant',
        access: 'write',
        createdAt: '2026-12-01T00:00:00Z',
        host: 'chatgpt.com',
      },
    ]
    installBridge(true)
    await renderSection()
    await expect
      .element(page.getByRole('group', { name: 'ChatGPT' }).getByText('Connected'))
      .toBeVisible()
    await expect
      .element(page.getByRole('group', { name: 'Claude' }).getByRole('button', { name: 'Connect' }))
      .toBeVisible()
  })

  it('offers Kore Cloud first when it is not set up', async () => {
    installBridge(false)
    await renderSection()
    await page.getByRole('group', { name: 'Claude' }).getByRole('button').click()
    const dialog = page.getByRole('dialog', { name: 'Add Kore to Claude' })
    await expect.element(dialog.getByText(/reaches your notes through Kore Cloud/)).toBeVisible()
    await dialog.getByRole('button', { name: 'Set up Kore Cloud' }).click()
    expect(navigate).toHaveBeenCalledWith({ kind: 'settings', group: 'sync' })
  })
})
