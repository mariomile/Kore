import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '@kore/core'
import { MemoryKitUpdate } from './memory-kit-update'

const GRAPH = { root: '/graphs/Personal', name: 'Personal', generation: 7 }
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: GRAPH }),
}))

let version: string
let upgradeCalls: Array<Record<string, unknown>>
let failUpgrade: boolean

function status(): Record<string, unknown> {
  return {
    version,
    script: 'System/scripts/brain.mjs',
    trust: 'trusted',
    digest: 'a'.repeat(64),
    bundled: '0.5',
  }
}

beforeEach(() => {
  version = '0.4'
  upgradeCalls = []
  failUpgrade = false
  setBridge({
    invoke: async (command, args) => {
      switch (command) {
        case 'kit_script_status':
          return status()
        case 'kit_upgrade':
          upgradeCalls.push(args ?? {})
          if (failUpgrade) throw new Error('the memory update failed: no network')
          version = '0.5'
          return status()
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    listen: async () => () => {},
  })
})

afterEach(() => {
  setBridge(null)
})

async function renderCard(): Promise<void> {
  const queryClient = new QueryClient({ defaultOptions: { queries: { retry: false } } })
  await render(
    <QueryClientProvider client={queryClient}>
      <MemoryKitUpdate />
    </QueryClientProvider>,
  )
}

describe('MemoryKitUpdate', () => {
  it('offers the shipped kit and disappears once the vault runs it', async () => {
    await renderCard()
    await expect.element(page.getByText('cyber-brain 0.5 is ready')).toBeVisible()
    await expect.element(page.getByText(/This vault runs 0\.4/)).toBeVisible()
    await page.getByRole('button', { name: 'Update memory' }).click()
    await expect.poll(() => upgradeCalls).toEqual([{ generation: 7 }])
    await expect.poll(() => page.getByText('cyber-brain 0.5 is ready').query()).toBeNull()
  })

  it('stays hidden when the vault is current', async () => {
    version = '0.5'
    await renderCard()
    await new Promise((resolve) => setTimeout(resolve, 100))
    expect(page.getByRole('button', { name: 'Update memory' }).query()).toBeNull()
  })

  it('says why an update failed and keeps the button', async () => {
    failUpgrade = true
    await renderCard()
    await page.getByRole('button', { name: 'Update memory' }).click()
    await expect.element(page.getByText(/no network/)).toBeVisible()
    await expect.element(page.getByRole('button', { name: 'Update memory' })).toBeEnabled()
  })
})
