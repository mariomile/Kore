import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '@kore/core'
import { AgentsAdvancedSection } from './agents-advanced-section'

// A browser-mode module mock materializes value exports once, so this file
// keeps the flag statically true; the off-macOS test lives in
// `agents-section-non-macos.test.tsx`.
vi.mock('@/lib/platform', () => ({
  isMacosDesktop: true,
  isNativeShell: () => true,
}))

const GRAPH = { root: '/graphs/Personal', name: 'Personal', generation: 7 }
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: GRAPH }),
}))

vi.mock('@/providers/settings-provider', async () => {
  const { DEFAULT_SETTINGS } = await import('@kore/core')
  return {
    useSettings: () => ({
      settings: DEFAULT_SETTINGS,
      updateSettings: () => {},
    }),
  }
})

type InstallState = 'missing' | 'current' | 'stale' | 'conflict'

const SKILL_NAMES = [
  'kore-graph-personal',
  'kore-markdown',
  'kore-collections',
  'kore-agent-memory',
  'kore-canvas',
]

let installStates: Record<string, InstallState>
let installCalls: Array<Record<string, unknown>>
let uninstallCalls: Array<Record<string, unknown>>

function setAll(state: InstallState): void {
  installStates = Object.fromEntries(SKILL_NAMES.map((name) => [name, state]))
}

function statusPayload(): Record<string, unknown> {
  return {
    skillsRoot: '/Users/me/.agents/skills',
    cliPath: '/Applications/Kore.app/Contents/MacOS/kore',
    skills: SKILL_NAMES.map((name) => ({
      skillName: name,
      skillPath: `/Users/me/.agents/skills/${name}/SKILL.md`,
      installState: installStates[name],
    })),
  }
}

function installFakeBridge(): void {
  installCalls = []
  uninstallCalls = []
  setBridge({
    invoke: async (command, args) => {
      switch (command) {
        case 'skill_status':
          return statusPayload()
        case 'secret_get':
          // Kore Cloud is not set up.
          return null
        case 'mcp_client_servers':
          return [
            {
              client: 'Claude Desktop',
              name: 'kore',
              command: '/Applications/Kore.app/Contents/MacOS/kore',
              args: ['--graph', '/graphs/Old place', 'mcp'],
              env: {},
            },
          ]
        case 'skill_install': {
          installCalls.push(args ?? {})
          for (const name of SKILL_NAMES) {
            if (installStates[name] !== 'conflict') {
              installStates[name] = 'current'
            }
          }
          return statusPayload()
        }
        case 'skill_uninstall': {
          uninstallCalls.push(args ?? {})
          for (const name of SKILL_NAMES) {
            if (installStates[name] !== 'conflict') {
              installStates[name] = 'missing'
            }
          }
          return statusPayload()
        }
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    listen: async () => () => {},
  })
}

async function renderSection(): Promise<void> {
  const queryClient = new QueryClient({
    defaultOptions: { queries: { retry: false } },
  })
  await render(
    <QueryClientProvider client={queryClient}>
      <AgentsAdvancedSection />
    </QueryClientProvider>,
  )
}

beforeEach(() => {
  // Advanced starts folded; these tests read what is inside.
  localStorage.setItem('kore.settings.section-collapsed:agents-advanced', '0')
  setAll('missing')
  installFakeBridge()
})

afterEach(() => {
  setBridge(null)
  localStorage.removeItem('kore.settings.section-collapsed:agents-advanced')
})

describe('AgentsAdvancedSection', () => {
  it('starts folded behind its heading until opened', async () => {
    localStorage.removeItem('kore.settings.section-collapsed:agents-advanced')
    await renderSection()
    const heading = page.getByRole('button', { name: 'Advanced' })
    await expect.element(heading).toHaveAttribute('aria-expanded', 'false')
    expect(page.getByText('Agent skills').query()).toBeNull()
    await heading.click()
    await expect.element(page.getByText('Agent skills')).toBeVisible()
  })

  it('installs every bundled skill with the graph generation pinned', async () => {
    await renderSection()
    for (const name of SKILL_NAMES) {
      await expect.element(page.getByText(name)).toBeInTheDocument()
    }
    await page.getByRole('button', { name: 'Install skills' }).click()

    expect(installCalls).toEqual([{ generation: GRAPH.generation }])
    await expect.element(page.getByText('/Users/me/.agents/skills')).toBeInTheDocument()
    expect(page.getByRole('button', { name: 'Install skills' }).query()).toBeNull()
    expect(page.getByText('Installed').all()).toHaveLength(SKILL_NAMES.length + 1)
  })

  it('offers an update when one skill is stale and removal for any managed one', async () => {
    setAll('current')
    installStates['kore-collections'] = 'stale'
    await renderSection()

    await expect.element(page.getByText('Update available')).toBeInTheDocument()
    await expect.element(page.getByRole('button', { name: 'Update skills' })).toBeInTheDocument()

    await page.getByRole('button', { name: 'Remove' }).click()
    await expect.element(page.getByRole('button', { name: 'Install skills' })).toBeInTheDocument()
    expect(uninstallCalls).toEqual([{ generation: GRAPH.generation }])
  })

  it('flags an unmanaged file per skill and still installs the others', async () => {
    installStates['kore-markdown'] = 'conflict'
    await renderSection()

    await expect.element(page.getByText(/Kore doesn’t manage/)).toBeInTheDocument()
    await page.getByRole('button', { name: 'Install skills' }).click()

    expect(installCalls).toEqual([{ generation: GRAPH.generation }])
    await expect.element(page.getByText(/Kore doesn’t manage/)).toBeInTheDocument()
    expect(page.getByText('Installed').all()).toHaveLength(SKILL_NAMES.length - 1)
    expect(page.getByRole('button', { name: 'Install skills' }).query()).toBeNull()
  })

  it('groups the ways in by where the agent runs, each saying when it works', async () => {
    await renderSection()
    for (const [title, when] of [
      ['On this Mac', 'While this Mac is on'],
      ['Without Kore Cloud', 'While Kore T is open'],
    ] as const) {
      await expect.element(page.getByRole('heading', { name: title })).toBeVisible()
      await expect.element(page.getByText(when, { exact: true })).toBeVisible()
    }
    // The GitHub repository works with this Mac off; Kore Cloud lives on the Sync page.
    expect(page.getByRole('heading', { name: 'Always on' }).query()).toBeNull()
    await expect
      .element(page.getByRole('heading', { name: 'With their own computer' }))
      .toBeVisible()
    expect(page.getByText('Always', { exact: true }).elements()).toHaveLength(1)
    // No sync provider here: the repo path explains what it needs first.
    await expect.element(page.getByText(/Turn on GitHub sync first/)).toBeVisible()
  })

  it('shows an MCP config that follows the vault, read-only on request, and names older pinned ones', async () => {
    await renderSection()
    const config = page.getByText(/"mcpServers"/)
    await expect.element(config).toHaveTextContent('/Applications/Kore.app/Contents/MacOS/kore')
    expect(config.element().textContent).not.toContain('--graph')
    expect(config.element().textContent).not.toContain('--read-only')
    await expect
      .element(page.getByRole('alert'))
      .toHaveTextContent('Claude Desktop uses an older config tied to one folder')

    await page.getByRole('switch', { name: 'Read-only' }).click()
    await expect.element(config).toHaveTextContent('--read-only')
  })
})
