import { afterEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '../ipc/bridge'
import { KORE_CLOUD_SECRET, refreshKoreCloudWorker, type StoredKoreCloud } from './app'
import type { Fetch } from './cloudflare'
import { WORKER_VERSION, isOlderVersion } from './worker-version'

afterEach(() => setBridge(null))

const stored: StoredKoreCloud = {
  url: 'https://kore-cloud.me.workers.dev',
  ownerKey: 'owner-key',
  accountId: 'acc',
  workerName: 'kore-cloud',
  vaultRoot: '/vault',
}

function keep(saved: StoredKoreCloud | null): void {
  setBridge({
    invoke: async (command: string, args: Record<string, unknown> = {}) => {
      if (command === 'secret_get' && args.name === KORE_CLOUD_SECRET) {
        return saved === null ? null : JSON.stringify(saved)
      }
      if (command === 'secret_get') {
        return null
      }
      throw new Error(`unexpected command ${command}`)
    },
    listen: async () => () => {},
  })
}

function workerAt(version: string | null): Fetch {
  return async () =>
    version === null
      ? new Response('down', { status: 503 })
      : Response.json({ name: 'kore', version })
}

describe('isOlderVersion', () => {
  it('compares dotted versions part by part', () => {
    expect(isOlderVersion('0.3.0', '0.4.1')).toBe(true)
    expect(isOlderVersion('0.4.0', '0.4.1')).toBe(true)
    expect(isOlderVersion('0.4.1', '0.4.1')).toBe(false)
    expect(isOlderVersion('0.10.0', '0.4.1')).toBe(false)
    expect(isOlderVersion('nonsense', '0.4.1')).toBe(true)
  })
})

describe('refreshKoreCloudWorker', () => {
  it('leaves an up-to-date Worker alone without loading the bundle', async () => {
    keep({ ...stored, token: 'cf-token' })
    const loadBundle = vi.fn(async () => 'export default {}')
    expect(await refreshKoreCloudWorker({ fetch: workerAt(WORKER_VERSION), loadBundle })).toBe(
      'current',
    )
    expect(loadBundle).not.toHaveBeenCalled()
  })

  it('asks for a token once when an older Worker was set up before tokens were kept', async () => {
    keep(stored)
    const loadBundle = vi.fn(async () => 'export default {}')
    expect(await refreshKoreCloudWorker({ fetch: workerAt('0.3.0'), loadBundle })).toBe(
      'needs-token',
    )
    expect(loadBundle).not.toHaveBeenCalled()
  })

  it('waits while the Worker does not answer', async () => {
    keep({ ...stored, token: 'cf-token' })
    const loadBundle = vi.fn(async () => 'export default {}')
    expect(await refreshKoreCloudWorker({ fetch: workerAt(null), loadBundle })).toBe('unreachable')
  })

  it('does nothing without Kore Cloud', async () => {
    keep(null)
    const loadBundle = vi.fn(async () => '')
    expect(await refreshKoreCloudWorker({ fetch: workerAt('0.1.0'), loadBundle })).toBe('current')
  })
})
