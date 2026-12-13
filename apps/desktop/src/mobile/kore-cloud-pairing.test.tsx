import { render } from 'vitest-browser-react'
import { page } from 'vitest/browser'
import { afterEach, beforeEach, describe, expect, it, vi } from 'vitest'
import { pairingLink, setBridge } from '@kore/core'
import { KoreCloudPairing } from './kore-cloud-pairing'

const mocks = vi.hoisted(() => ({
  access: null as { url: string } | null,
  restart: vi.fn(),
  completeOnboarding: vi.fn(async (_kind: string, _root?: string, _options?: unknown) => {}),
  fetch: vi.fn<(input: RequestInfo | URL, init?: RequestInit) => Promise<Response>>(),
}))

vi.mock('@/providers/cloud-sync-provider', () => ({
  useCloudSync: () => ({
    access: mocks.access,
    status: null,
    confirmDeletions: async () => {},
    restart: mocks.restart,
  }),
}))
vi.mock('@/providers/graph-provider', () => ({
  useGraph: () => ({ completeOnboarding: mocks.completeOnboarding }),
}))
vi.mock('@/lib/provider-fetch', () => ({ providerFetch: mocks.fetch }))

const graph = { root: '/var/mobile/Documents', name: 'Documents', generation: 3 } as never
const WORKER = 'https://kore-cloud.me.workers.dev'
const CODE = 'ab'.repeat(24)

let queued: string[]
let secrets: Map<string, string>

beforeEach(() => {
  queued = [pairingLink({ url: WORKER, code: CODE })]
  secrets = new Map()
  mocks.access = null
  mocks.restart.mockReset()
  mocks.completeOnboarding.mockClear()
  mocks.fetch.mockReset()
  setBridge({
    invoke: async (command, args = {}) => {
      switch (command) {
        case 'opened_urls_take': {
          const taken = queued
          queued = []
          return taken
        }
        case 'mobile_storage_local':
          return '/var/mobile/Documents'
        case 'secret_set':
          secrets.set(args.name as string, args.value as string)
          return null
        default:
          throw new Error(`unexpected command ${command}`)
      }
    },
    listen: async () => () => {},
  })
})

afterEach(() => setBridge(null))

describe('KoreCloudPairing', () => {
  it('asks once, then trades the code for this phone’s own key', async () => {
    mocks.fetch.mockResolvedValue(
      Response.json({
        key: 'device-key',
        device: { id: 'd1', name: 'iPhone', kind: 'iphone', createdAt: '', lastSeenAt: '' },
      }),
    )
    await render(<KoreCloudPairing graph={graph} />)
    await expect.element(page.getByText('Connect to Kore Cloud')).toBeInTheDocument()
    await page.getByRole('button', { name: 'Connect' }).click()
    await vi.waitFor(() => expect(mocks.restart).toHaveBeenCalledOnce())
    const [url, init] = mocks.fetch.mock.calls[0] ?? []
    expect(url).toBe(`${WORKER}/devices/claim`)
    expect(JSON.parse(String(init?.body))).toEqual({ code: CODE, name: 'iPhone', kind: 'iphone' })
    expect(JSON.parse(secrets.get('kore-cloud-device') ?? '{}')).toEqual({
      url: WORKER,
      key: 'device-key',
      deviceId: 'd1',
      vaultRoot: '/var/mobile/Documents',
    })
  })

  it('moves a vault in iCloud Drive onto the iPhone before it syncs', async () => {
    mocks.fetch.mockResolvedValue(
      Response.json({
        key: 'device-key',
        device: { id: 'd1', name: 'iPhone', kind: 'iphone', createdAt: '', lastSeenAt: '' },
      }),
    )
    const icloud = {
      root: '/private/var/mobile/Library/Mobile Documents/iCloud~app~kore/Documents/marioverse.ai',
      name: 'marioverse.ai',
      generation: 3,
    } as never
    await render(<KoreCloudPairing graph={icloud} />)
    await expect.element(page.getByText(/outside iCloud Drive/)).toBeInTheDocument()
    await page.getByRole('button', { name: 'Connect' }).click()
    await vi.waitFor(() =>
      expect(mocks.completeOnboarding).toHaveBeenCalledWith('local', '/var/mobile/Documents', {
        seedFirstRun: false,
      }),
    )
    expect(mocks.restart).not.toHaveBeenCalled()
    expect(JSON.parse(secrets.get('kore-cloud-device') ?? '{}')).toMatchObject({
      vaultRoot: '/var/mobile/Documents',
    })
  })

  it('says so in plain words when the code was already used', async () => {
    mocks.fetch.mockResolvedValue(new Response('gone', { status: 410 }))
    await render(<KoreCloudPairing graph={graph} />)
    await page.getByRole('button', { name: 'Connect' }).click()
    await expect
      .element(page.getByText('This code expired or was already used. Show a new one on your Mac.'))
      .toBeInTheDocument()
    expect(mocks.restart).not.toHaveBeenCalled()
    expect(secrets.size).toBe(0)
  })

  it('ignores opened links that are not an invite', async () => {
    queued = ['kore://record-audio']
    await render(<KoreCloudPairing graph={graph} />)
    await new Promise((resolve) => setTimeout(resolve, 50))
    expect(page.getByText('Connect to Kore Cloud').query()).toBeNull()
  })

  it('says so when this phone already syncs with that Kore Cloud', async () => {
    mocks.access = { url: WORKER }
    await render(<KoreCloudPairing graph={graph} />)
    await expect.element(page.getByText(/already connected to this Kore Cloud/)).toBeInTheDocument()
    expect(page.getByRole('button', { name: 'Connect' }).query()).toBeNull()
    await page.getByRole('button', { name: 'Done' }).click()
    expect(mocks.fetch).not.toHaveBeenCalled()
  })
})
