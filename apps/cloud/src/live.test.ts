import { describe, expect, it } from 'vitest'
import { AgentActivity } from './agent-activity'
import { fakeD1 } from './d1-fake'
import { DeviceRegistry } from './devices'
import { fakeKV } from './kv-fake'
import { LIVE_PROTOCOL, PUSH_DELAY_MS, VaultLive, sendableCloseCode } from './live'
import { PushRegistry, type ApnsSend } from './push'
import { NoteStore } from './store'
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

  it('tells every open window apart what changed: the notes, or the order and the pins', async () => {
    const heard: string[] = []
    const closing = {
      send: () => {
        throw new Error('closing')
      },
    }
    const open = { send: (message: string) => void heard.push(message) }
    const object = new VaultLive({ getWebSockets: () => [closing, open] } as never, env)
    await object.notify(7)
    await object.organized(3)
    // The apps look for this start of the text.
    expect(heard).toEqual(['{"seq":7}', '{"organization":3}'])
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

describe('silent pushes', () => {
  async function pushEnv() {
    const pair = (await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, [
      'sign',
    ])) as CryptoKeyPair
    const der = new Uint8Array(
      (await crypto.subtle.exportKey('pkcs8', pair.privateKey)) as ArrayBuffer,
    )
    const sent: Parameters<ApnsSend>[0][] = []
    let scheduled = 0
    const pushStub = { ...stub, schedulePush: async () => void (scheduled += 1) }
    const local = {
      DB: fakeD1().binding,
      OAUTH_KV: fakeKV(),
      KORE_OWNER_KEY: KEY,
      LIVE: { idFromName: () => 'id', get: () => pushStub },
      APNS_KEY: `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----`,
      APNS_KEY_ID: 'KEY123',
      APNS_SEND: (async (push) => {
        sent.push(push)
        return { status: 200, reason: null }
      }) satisfies ApnsSend,
    } as unknown as Env
    // The schema is ensured once per isolate, for the first database only.
    await new NoteStore(local.DB).ensureSchema()
    const call = (path: string, init: RequestInit) =>
      worker.fetch(new Request(`https://kore.example${path}`, init) as never, local, ctx)
    const phone = async (token: string) => {
      const { code } = (await (
        await call('/devices/pair', { method: 'POST', headers: { authorization: `Bearer ${KEY}` } })
      ).json()) as { code: string }
      const { key } = (await (
        await call('/devices/claim', {
          method: 'POST',
          body: JSON.stringify({ code, name: token, kind: 'iphone' }),
        })
      ).json()) as { key: string }
      await call('/devices/push-token', {
        method: 'POST',
        headers: { authorization: `Bearer ${key}` },
        body: JSON.stringify({ token, env: 'production', topic: 'app.kore.native.proto' }),
      })
      return key
    }
    return { local, call, phone, sent, scheduled: () => scheduled }
  }

  it('marks the other phones for a batch of writes and pushes them, never the phone that made it', async () => {
    const { local, call, phone, sent, scheduled } = await pushEnv()
    const writer = await phone('a'.repeat(64))
    await phone('b'.repeat(64))
    await call('/sync/push', {
      method: 'POST',
      headers: { authorization: `Bearer ${writer}` },
      body: JSON.stringify({
        writes: [
          { path: 'a.md', source: '# A\n', baseVersion: 0 },
          { path: 'b.md', source: '# B\n', baseVersion: 0 },
        ],
      }),
    })
    await Promise.all(waits)
    // One batch of writes, one mark (every later batch marks again).
    expect(scheduled()).toBe(1)
    const alarms: number[] = []
    const object = new VaultLive(
      {
        storage: {
          get: async () => undefined,
          getAlarm: async () => null,
          setAlarm: async (at: number) => void alarms.push(at),
        },
      } as never,
      local,
    )
    await object.schedulePush()
    expect(alarms[0]).toBeGreaterThanOrEqual(Date.now() + PUSH_DELAY_MS - 1_000)
    await object.alarm()
    expect(sent.map((push) => push.token)).toEqual(['b'.repeat(64)])
    expect(sent[0]?.seq).toBeGreaterThanOrEqual(2)
  })

  it('keeps a sooner alarm a write set while the push was being sent', async () => {
    const { local, phone } = await pushEnv()
    await phone('a'.repeat(64))
    await new PushRegistry(local.DB).markPending(null)
    let alarm: number | null = null
    const object = new VaultLive(
      {
        storage: {
          get: async () => undefined,
          getAlarm: async () => alarm,
          setAlarm: async (at: number) => void (alarm = at),
        },
      } as never,
      {
        ...local,
        APNS_SEND: async () => {
          await object.schedulePush()
          return { status: 503, reason: null }
        },
      },
    )
    await object.alarm()
    expect(alarm).toBeLessThanOrEqual(Date.now() + PUSH_DELAY_MS)
  })

  it('sends an activity while silent pushes keep failing, and leaves the failure to Cloudflare’s retries', async () => {
    const { local, phone } = await pushEnv()
    const key = await phone('a'.repeat(64))
    const { id } = (await new DeviceRegistry(local.DB).authenticate(key))!
    await new AgentActivity(local.DB).setToken(id, 'start', {
      token: 'c'.repeat(64),
      env: 'production',
      topic: 'app.kore.native.proto',
    })
    await new PushRegistry(local.DB).markPending(null)
    const stored = new Map<string, unknown>()
    const alarms: number[] = []
    const started: string[] = []
    const object = new VaultLive(
      {
        storage: {
          get: async (name: string) => stored.get(name),
          put: async (name: string, value: unknown) => void stored.set(name, value),
          getAlarm: async () => null,
          setAlarm: async (at: number) => void alarms.push(at),
        },
      } as never,
      {
        ...local,
        // The feed's position is what a silent push reads first.
        DB: {
          ...local.DB,
          batch: local.DB.batch.bind(local.DB),
          prepare: (sql: string) => {
            if (sql.includes('counters')) {
              throw new Error('daily allowance spent')
            }
            return local.DB.prepare(sql)
          },
        },
        ACTIVITY_SEND: async (push) => {
          started.push(push.token)
          return { status: 200, reason: null }
        },
      } as Env,
    )
    await object.schedulePush('Claude')
    alarms.length = 0
    await expect(object.alarm()).rejects.toThrow('daily allowance spent')
    expect(started).toEqual(['c'.repeat(64)])
    // Only the activity's end is due: no alarm of its own for what failed.
    expect(alarms).toHaveLength(1)
    expect(alarms[0]).toBeGreaterThan(Date.now() + 100_000)
  })

  it('sets no alarm when nothing can be sent, so a broken key is not tried for ever', async () => {
    const { local, phone } = await pushEnv()
    await phone('a'.repeat(64))
    await new PushRegistry(local.DB).markPending(null)
    const alarms: number[] = []
    const object = new VaultLive(
      {
        storage: {
          get: async () => undefined,
          getAlarm: async () => null,
          setAlarm: async (at: number) => void alarms.push(at),
        },
      } as never,
      { ...local, APNS_KEY: 'not a key', APNS_KEY_ID: 'BROKEN' },
    )
    await expect(object.alarm()).rejects.toThrow()
    expect(alarms).toEqual([])
  })

  it('pulls a later trailing alarm forward for a new write, never pushes one back', async () => {
    const { local } = await pushEnv()
    let alarm: number | null = Date.now() + 25_000
    const object = new VaultLive(
      {
        storage: {
          get: async () => undefined,
          getAlarm: async () => alarm,
          setAlarm: async (at: number) => void (alarm = at),
        },
      } as never,
      local,
    )
    await object.schedulePush()
    expect(alarm).toBeLessThanOrEqual(Date.now() + PUSH_DELAY_MS)
    const soon = alarm
    await object.schedulePush()
    expect(alarm).toBe(soon)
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
