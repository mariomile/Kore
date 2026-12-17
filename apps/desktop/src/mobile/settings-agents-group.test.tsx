import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { QueryClient, QueryClientProvider } from '@tanstack/react-query'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '@kore/core'
import { MobileAgentsGroup } from './settings-agents-group'

vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ graph: { root: '/vaults/marioverse', name: 'marioverse', generation: 1 } }),
}))
vi.mock('@/lib/provider-fetch', () => ({
  providerFetch: async () => Response.json({ agents: [] }),
}))

const WORKER = 'https://kore-cloud.mario.workers.dev'

describe('MobileAgentsGroup', () => {
  afterEach(() => {
    setBridge(null)
  })

  it('opens an agent’s steps from its row, with the phone’s own key', async () => {
    setBridge({
      invoke: async (command, args) => {
        if (command === 'secret_get') {
          return (args as { name: string }).name === 'kore-cloud-device'
            ? JSON.stringify({
                url: WORKER,
                key: 'phone-key',
                deviceId: 'd1',
                vaultRoot: '/vaults/marioverse',
              })
            : null
        }
        throw new Error(`unexpected command ${command}`)
      },
      listen: async () => () => {},
    })
    await render(
      <QueryClientProvider client={new QueryClient()}>
        <MobileAgentsGroup />
      </QueryClientProvider>,
    )
    await page.getByRole('listitem', { name: 'ChatGPT', exact: true }).getByRole('button').click()
    const sheet = page.getByRole('dialog', { name: 'Connect ChatGPT' })
    await expect.element(sheet.getByRole('button', { name: 'Copy link' })).toBeVisible()
    await expect.element(sheet.getByRole('button', { name: 'Copy key' })).toBeVisible()
    await expect.element(sheet.getByText('Waiting for ChatGPT to connect…')).toBeVisible()
  })
})
