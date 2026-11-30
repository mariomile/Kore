import { describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { fakeKV } from './kv-fake'
import { LIVE_PROTOCOL, sendableCloseCode } from './live'
import worker, { type Env } from './worker'

const KEY = 'live-owner-key'
const forwarded: Request[] = []
const notified: number[] = []
const waits: Promise<unknown>[] = []

const stub = {
  fetch: async (request: Request) => {
    forwarded.push(request)
    return new Response('upgraded')
  },
  notify: async (seq: number) => {
    notified.push(seq)
  },
}
const env = {
  DB: fakeD1().binding,
  OAUTH_KV: fakeKV(),
  KORE_OWNER_KEY: KEY,
  LIVE: { idFromName: () => 'id', get: () => stub },
} as unknown as Env
const ctx = {
  waitUntil: (promise: Promise<unknown>) => {
    waits.push(promise)
  },
  passThroughOnException: () => {},
  props: {},
} as unknown as ExecutionContext

function live(headers: Record<string, string>): Promise<Response> {
  return worker.fetch(new Request('https://kore.example/sync/live', { headers }) as never, env, ctx)
}

describe('live channel', () => {
  it('opens only for a WebSocket that offers the owner key', async () => {
    expect((await live({})).status).toBe(426)
    expect(
      (await live({ upgrade: 'websocket', 'sec-websocket-protocol': `${LIVE_PROTOCOL}, wrong` }))
        .status,
    ).toBe(401)
    const opened = await live({
      upgrade: 'websocket',
      'sec-websocket-protocol': `${LIVE_PROTOCOL}, ${KEY}`,
    })
    expect(await opened.text()).toBe('upgraded')
    expect(forwarded).toHaveLength(1)
  })

  it('wakes the channel after a push changes the vault', async () => {
    await worker.fetch(
      new Request('https://kore.example/sync/push', {
        method: 'POST',
        headers: { authorization: `Bearer ${KEY}` },
        body: JSON.stringify({ writes: [{ path: 'a.md', source: '# A\n', baseVersion: 0 }] }),
      }) as never,
      env,
      ctx,
    )
    await Promise.all(waits)
    expect(notified).toEqual([1])
  })

  it('is absent on a Worker deployed without it', async () => {
    const response = await worker.fetch(
      new Request('https://kore.example/sync/live', { headers: { upgrade: 'websocket' } }) as never,
      { ...env, LIVE: undefined } as unknown as Env,
      ctx,
    )
    expect(response.status).toBe(404)
  })
})

describe('closing a live socket', () => {
  it('answers a dropped client with a code the runtime accepts', () => {
    expect(sendableCloseCode(1006)).toBe(1000)
    expect(sendableCloseCode(1005)).toBe(1000)
    expect(sendableCloseCode(1015)).toBe(1000)
    expect(sendableCloseCode(0)).toBe(1000)
  })

  it('echoes a code the client chose', () => {
    expect(sendableCloseCode(1000)).toBe(1000)
    expect(sendableCloseCode(1001)).toBe(1001)
    expect(sendableCloseCode(4000)).toBe(4000)
  })
})
