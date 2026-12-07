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

function row(name: string) {
  return page.getByRole('listitem', { name, exact: true })
}

describe('AgentsSection', () => {
  it('puts the Kore link on top and one list of agents, each with Add', async () => {
    installBridge(true)
    await renderSection()
    await expect.element(page.getByText(`${WORKER}/mcp`)).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'Copy key' })).toBeVisible()
    for (const name of ['Claude', 'ChatGPT', 'Grok', 'Instinct', 'Cursor', 'Any other app']) {
      await expect.element(row(name).getByRole('button', { name: 'Add' })).toBeVisible()
    }
    await expect.element(row('Codex').getByRole('button', { name: 'Copy command' })).toBeVisible()
  })

  it('walks through adding Kore to ChatGPT and says when it connected', async () => {
    installBridge(true)
    await renderSection()
    await row('ChatGPT').getByRole('button', { name: 'Add' }).click()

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

  it('opens Claude with Kore already filled in as the connector', async () => {
    installBridge(true)
    await renderSection()
    await row('Claude').getByRole('button', { name: 'Add' }).click()
    const dialog = page.getByRole('dialog', { name: 'Add Kore to Claude' })
    await expect.element(dialog.getByRole('button', { name: 'Copy link' })).not.toBeInTheDocument()
    await dialog.getByRole('button', { name: 'Open Claude' }).click()
    const url = new URL(opened.at(-1) ?? '')
    expect(`${url.origin}${url.pathname}`).toBe('https://claude.ai/customize/connectors')
    expect(url.searchParams.get('modal')).toBe('add-custom-connector')
    expect(url.searchParams.get('connectorName')).toBe('Kore')
    expect(url.searchParams.get('connectorUrl')).toBe(`${WORKER}/mcp`)
  })

  it('adds Kore to Instinct with a message to send it', async () => {
    installBridge(true)
    await renderSection()
    await row('Instinct').getByRole('button', { name: 'Add' }).click()
    const dialog = page.getByRole('dialog', { name: 'Add Kore to Instinct' })
    await expect.element(dialog.getByRole('button', { name: 'Copy message' })).toBeVisible()
    await expect.element(dialog.getByRole('button', { name: 'Copy key' })).toBeVisible()
  })

  it('gives any other app the link, the key and a JSON config', async () => {
    installBridge(true)
    await renderSection()
    await row('Any other app').getByRole('button', { name: 'Add' }).click()
    const dialog = page.getByRole('dialog', { name: 'Add Kore to any app' })
    for (const name of ['Copy link', 'Copy key', 'Copy JSON']) {
      await expect.element(dialog.getByRole('button', { name })).toBeVisible()
    }
  })

  it('shows connected agents, disconnects one, and lists agents it does not know', async () => {
    agents = [
      { id: 'c1', name: 'Claude', access: 'write', createdAt: '2026-12-01T00:00:00Z' },
      { id: 'g1', name: 'Grok', access: 'read', createdAt: '2026-12-01T00:00:00Z' },
      { id: 'o1', name: 'Night bot', access: 'read', createdAt: '2026-12-01T00:00:00Z' },
    ]
    installBridge(true)
    await renderSection()
    await expect.element(row('Claude').getByText('Connected')).toBeVisible()
    await expect.element(row('Night bot').getByText('Reads your notes')).toBeVisible()
    await page.getByRole('button', { name: 'Grok options' }).click()
    await page.getByRole('menuitem', { name: 'Disconnect Grok' }).click()
    await expect.element(row('Grok').getByRole('button', { name: 'Add' })).toBeVisible()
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
    await expect.element(row('ChatGPT').getByText('Connected')).toBeVisible()
    await expect.element(row('Claude').getByRole('button', { name: 'Add' })).toBeVisible()
  })

  it('offers Kore Cloud first when it is not set up', async () => {
    installBridge(false)
    await renderSection()
    await row('Claude').getByRole('button', { name: 'Add' }).click()
    const dialog = page.getByRole('dialog', { name: 'Add Kore to Claude' })
    await expect.element(dialog.getByText(/reaches your notes through Kore Cloud/)).toBeVisible()
    await dialog.getByRole('button', { name: 'Set up Kore Cloud' }).click()
    expect(navigate).toHaveBeenCalledWith({ kind: 'settings', group: 'sync' })
  })
})
