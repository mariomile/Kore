import { afterEach, describe, expect, it, vi } from 'vitest'
import { setBridge } from '../ipc/bridge'
import {
  KORE_CLOUD_SECRET,
  refreshKoreCloudPlan,
  refreshKoreCloudWorker,
  type StoredKoreCloud,
} from './app'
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

/** A current Worker without files, and Cloudflare answering whether R2 is available. */
function filesOffWorker(r2: boolean): Fetch {
  return async (input) => {
    if (input.includes('/r2/buckets')) {
      return r2
        ? Response.json({ success: true, result: { buckets: [{ name: 'kore-files' }] } })
        : Response.json({ success: false, errors: [{ message: 'enable R2' }] }, { status: 403 })
    }
    if (input.endsWith('/info')) {
      return Response.json({ name: 'kore', version: WORKER_VERSION, files: false })
    }
    throw new Error(`unexpected ${input}`)
  }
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

  it('leaves a Worker without files alone while R2 is not available', async () => {
    keep({ ...stored, token: 'cf-token' })
    const loadBundle = vi.fn(async () => 'export default {}')
    expect(await refreshKoreCloudWorker({ fetch: filesOffWorker(false), loadBundle })).toBe(
      'current',
    )
    expect(loadBundle).not.toHaveBeenCalled()
  })

  it('installs the Worker again once R2 is available, to bind the bucket', async () => {
    keep({ ...stored, token: 'cf-token' })
    const loadBundle = vi.fn(async () => {
      throw new Error('bundle loaded')
    })
    vi.spyOn(console, 'error').mockImplementation(() => {})
    // The load is the sign the update started; the stand-in fails it on purpose.
    expect(await refreshKoreCloudWorker({ fetch: filesOffWorker(true), loadBundle })).toBe(
      'needs-token',
    )
    expect(loadBundle).toHaveBeenCalledOnce()
  })

  it('does nothing without Kore Cloud', async () => {
    keep(null)
    const loadBundle = vi.fn(async () => '')
    expect(await refreshKoreCloudWorker({ fetch: workerAt('0.1.0'), loadBundle })).toBe('current')
  })
})

describe('refreshKoreCloudPlan', () => {
  /** Cloudflare answering the subscriptions call, and the Worker recording what it is told. */
  function cloudflare(answer: Response): { fetch: Fetch; plans: unknown[] } {
    const plans: unknown[] = []
    const fetch: Fetch = async (input, init) => {
      if (input.startsWith('https://api.cloudflare.com/')) {
        expect(input).toContain('/accounts/acc/subscriptions')
        return answer.clone()
      }
      expect(input).toBe(`${stored.url}/storage/plan`)
      plans.push(JSON.parse(String(init?.body)))
      return Response.json({ plan: 'x' })
    }
    return { fetch, plans }
  }

  it('tells the Worker about an active Workers Paid subscription', async () => {
    keep({ ...stored, token: 'cf-token' })
    const { fetch, plans } = cloudflare(
      Response.json({
        success: true,
        result: [
          { state: 'Paid', rate_plan: { id: 'workers_paid' } },
          { state: 'Paid', rate_plan: { id: 'pro' } },
        ],
      }),
    )
    await refreshKoreCloudPlan({ fetch })
    expect(plans).toEqual([{ plan: 'paid' }])
  })

  it('says free when Workers Paid was cancelled', async () => {
    keep({ ...stored, token: 'cf-token' })
    const { fetch, plans } = cloudflare(
      Response.json({
        success: true,
        result: [{ state: 'Cancelled', rate_plan: { id: 'workers_paid' } }],
      }),
    )
    await refreshKoreCloudPlan({ fetch })
    expect(plans).toEqual([{ plan: 'free' }])
  })

  it('leaves the plan alone when the token cannot read billing', async () => {
    keep({ ...stored, token: 'cf-token' })
    const { fetch, plans } = cloudflare(
      Response.json(
        {
          success: false,
          errors: [{ code: 9109, message: 'Unauthorized to access requested resource' }],
        },
        { status: 403 },
      ),
    )
    await refreshKoreCloudPlan({ fetch })
    expect(plans).toEqual([])
  })

  it('does nothing without a kept token', async () => {
    keep(stored)
    const fetch = vi.fn<Fetch>()
    await refreshKoreCloudPlan({ fetch })
    expect(fetch).not.toHaveBeenCalled()
  })
})
