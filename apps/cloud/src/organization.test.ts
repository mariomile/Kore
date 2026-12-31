import { beforeEach, describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { fakeKV } from './kv-fake'
import { NoteStore } from './store'
import worker, { type Env } from './worker'

const KEY = 'organization-owner-key'
const owner = { authorization: `Bearer ${KEY}` }
const pins = {
  typeOrder: ['trip', 'book'],
  pinned: [{ folder: 'Trips', label: 'Away' }],
  pinnedPages: ['Pages/Map.html'],
}

let env: Env
let told: number[]
let waits: Promise<unknown>[]

beforeEach(async () => {
  told = []
  waits = []
  const stub = { organized: async (version: number) => void told.push(version) }
  env = {
    DB: fakeD1().binding,
    OAUTH_KV: fakeKV(),
    KORE_OWNER_KEY: KEY,
    LIVE: { idFromName: () => 'id', get: () => stub },
  } as unknown as Env
  // The schema is ensured once per isolate, for the first database only.
  await new NoteStore(env.DB).ensureSchema()
})

function call(path: string, init: RequestInit = {}): Promise<Response> {
  const ctx = {
    waitUntil: (work: Promise<unknown>) => void waits.push(work),
    passThroughOnException: () => {},
    props: {},
  } as unknown as ExecutionContext
  return worker.fetch(new Request(`https://kore.example${path}`, init) as never, env, ctx)
}

function put(headers: Record<string, string>, body: unknown): Promise<Response> {
  return call('/sync/organization', { method: 'PUT', headers, body: JSON.stringify(body) })
}

async function read(headers: Record<string, string>): Promise<unknown> {
  return await (await call('/sync/organization', { headers })).json()
}

async function phone(): Promise<Record<string, string>> {
  const pairing = await call('/devices/pair', { method: 'POST', headers: owner })
  const { code } = (await pairing.json()) as { code: string }
  const claim = await call('/devices/claim', {
    method: 'POST',
    body: JSON.stringify({ code, name: 'Phone', kind: 'iphone' }),
  })
  return { authorization: `Bearer ${((await claim.json()) as { key: string }).key}` }
}

describe('the order of types and the pins', () => {
  it('go from the Mac to a phone and back, and every open window hears of it', async () => {
    const asPhone = await phone()
    expect(await read(asPhone)).toEqual({ version: 0, organization: null })
    const first = await put(owner, { base: 0, organization: pins })
    expect(await first.json()).toEqual({ version: 1 })
    expect(await read(asPhone)).toEqual({ version: 1, organization: pins })
    const moved = { ...pins, typeOrder: ['book', 'trip'] }
    expect((await put(asPhone, { base: 1, organization: moved })).status).toBe(200)
    expect(await read(owner)).toEqual({ version: 2, organization: moved })
    await Promise.all(waits)
    expect(told).toEqual([1, 2])
  })

  it('are never put over a change the device has not read', async () => {
    expect((await put(owner, { base: 3, organization: pins })).status).toBe(409)
    const both = await Promise.all([
      put(owner, { base: 0, organization: pins }),
      put(owner, { base: 0, organization: { ...pins, typeOrder: ['late'] } }),
    ])
    expect(both.map((answer) => answer.status).sort()).toEqual([200, 409])
    expect(told).toHaveLength(1)
    expect(await read(owner)).toMatchObject({ version: 1 })
  })

  it('keep a kind of pin this Worker does not know, and refuse what is none', async () => {
    const newer = { pinned: [{ view: 'week' }] }
    expect((await put(owner, { base: 0, organization: newer })).status).toBe(200)
    expect(await read(owner)).toMatchObject({ organization: newer })
    for (const wrong of [
      null,
      { base: 1 },
      { base: -1, organization: pins },
      { base: 1, organization: { typeOrder: [3] } },
    ]) {
      expect((await put(owner, wrong)).status).toBe(400)
    }
    expect((await call('/sync/organization', { method: 'DELETE', headers: owner })).status).toBe(
      405,
    )
    expect((await put({}, { base: 1, organization: pins })).status).toBe(401)
    expect((await call('/sync/organization')).status).toBe(401)
  })
})
