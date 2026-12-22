import { createHash, randomBytes } from 'node:crypto'
import { afterEach, describe, expect, it, vi } from 'vitest'
import { fakeD1 } from './d1-fake'
import { DEFAULT_VAULT_LAYOUT, type VaultLayout } from '@kore/core/graph/vault-layout'
import { fakeKV } from './kv-fake'
import { MAX_REGISTRATIONS_PER_DAY, WORKER_VERSION } from './limits'
import worker, { type Env } from './worker'

const ORIGIN = 'https://kore-cloud.example.workers.dev'
const KEY = 'test-access-key'
const REDIRECT = 'https://claude.ai/api/mcp/auth_callback'

// One database for the file: the Worker ensures its schema once per isolate.
const env = { DB: fakeD1().binding, OAUTH_KV: fakeKV(), KORE_OWNER_KEY: KEY } as unknown as Env
const ctx = {
  waitUntil: () => {},
  passThroughOnException: () => {},
  props: {},
} as unknown as ExecutionContext

function fetchWorker(path: string, init?: RequestInit): Promise<Response> {
  return worker.fetch(new Request(`${ORIGIN}${path}`, init) as never, env, ctx)
}

function rpc(body: unknown, token: string) {
  return fetchWorker('/mcp', {
    method: 'POST',
    headers: { authorization: `Bearer ${token}`, 'content-type': 'application/json' },
    body: JSON.stringify(body),
  })
}

let registered = 0

interface AgentChoice {
  name: string
  access: 'read' | 'write'
  key?: string
}

interface SignedIn {
  clientId: string
  accessToken: string
  refreshToken: string
}

async function connectAgent(choice: AgentChoice): Promise<string> {
  return (await signInAgent(choice)).accessToken
}

/** The whole OAuth sign-in an agent like Claude does, approved with `key`. */
async function signInAgent(choice: AgentChoice): Promise<SignedIn> {
  const registration = (await (
    await fetchWorker('/oauth/register', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        client_name: 'Claude',
        redirect_uris: [REDIRECT],
        token_endpoint_auth_method: 'none',
        grant_types: ['authorization_code', 'refresh_token'],
      }),
    })
  ).json()) as { client_id: string }
  registered += 1
  const verifier = randomBytes(32).toString('base64url')
  const challenge = createHash('sha256').update(verifier).digest('base64url')
  const query = new URLSearchParams({
    response_type: 'code',
    client_id: registration.client_id,
    redirect_uri: REDIRECT,
    code_challenge: challenge,
    code_challenge_method: 'S256',
    state: 'xyz',
    scope: 'mcp offline_access',
    resource: `${ORIGIN}/mcp`,
  })
  const page = await fetchWorker(`/authorize?${query}`)
  const html = await page.text()
  expect(html).toContain('Connect Claude to Kore')
  expect(html).toContain('name="agent" value="Claude"')
  const cookie = page.headers.get('set-cookie')?.split(';')[0] ?? ''
  const handle = /name="handle" value="([^"]+)"/.exec(html)?.[1] ?? ''
  const submit = async (key: string) =>
    await fetchWorker('/authorize', {
      method: 'POST',
      redirect: 'manual',
      headers: { 'content-type': 'application/x-www-form-urlencoded', cookie },
      body: new URLSearchParams({
        handle,
        key,
        agent: choice.name,
        access: choice.access,
        decision: 'approve',
      }),
    })
  expect((await submit('wrong')).status).toBe(401)
  const approved = await submit(choice.key ?? KEY)
  expect(approved.status).toBe(302)
  const location = new URL(approved.headers.get('location') ?? '')
  expect(`${location.origin}${location.pathname}`).toBe(REDIRECT)
  const token = (await (
    await fetchWorker('/oauth/token', {
      method: 'POST',
      headers: { 'content-type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        grant_type: 'authorization_code',
        code: location.searchParams.get('code') ?? '',
        redirect_uri: REDIRECT,
        client_id: registration.client_id,
        code_verifier: verifier,
        resource: `${ORIGIN}/mcp`,
      }),
    })
  ).json()) as { access_token: string; refresh_token?: string }
  expect(token.refresh_token).toBeTruthy()
  return {
    clientId: registration.client_id,
    accessToken: token.access_token,
    refreshToken: token.refresh_token ?? '',
  }
}

function refresh(agent: SignedIn): Promise<Response> {
  return fetchWorker('/oauth/token', {
    method: 'POST',
    headers: { 'content-type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({
      grant_type: 'refresh_token',
      refresh_token: agent.refreshToken,
      client_id: agent.clientId,
    }),
  })
}

describe('Kore Cloud Worker', () => {
  it('guards sync with the access key', async () => {
    expect((await fetchWorker('/sync/changes')).status).toBe(401)
    expect(
      (await fetchWorker('/sync/changes', { headers: { authorization: 'Bearer nope' } })).status,
    ).toBe(401)
    const ok = await fetchWorker('/sync/push', {
      method: 'POST',
      headers: { authorization: `Bearer ${KEY}` },
      body: JSON.stringify({
        writes: [{ path: 'notes/pricing.md', source: '# Pricing\n\nseats\n', baseVersion: 0 }],
      }),
    })
    expect(ok.status).toBe(200)
  })

  it('keeps the text one app wrote when another app on the owner key replaces it', async () => {
    const push = (source: string, baseVersion: number, client: string) =>
      fetchWorker('/sync/push', {
        method: 'POST',
        headers: { authorization: `Bearer ${KEY}`, 'x-kore-client': client },
        body: JSON.stringify({ writes: [{ path: 'notes/two-apps.md', source, baseVersion }] }),
      })
    expect((await push('# One\n', 0, 'kore')).status).toBe(200)
    expect((await push('# One more\n', 1, 'kore')).status).toBe(200)
    expect((await push('# Two\n', 2, 'kore-native-mac')).status).toBe(200)
    const history = (await (
      await fetchWorker('/sync/history?path=notes/two-apps.md', {
        headers: { authorization: `Bearer ${KEY}` },
      })
    ).json()) as { versions: { version: number }[] }
    // Version 2 is kept although the writer (the owner) did not change.
    expect(history.versions.map((entry) => entry.version)).toEqual([2, 1])
  })

  it('answers MCP for the raw access key', async () => {
    const response = await rpc(
      {
        jsonrpc: '2.0',
        id: 1,
        method: 'tools/call',
        params: { name: 'search', arguments: { query: 'seats' } },
      },
      KEY,
    )
    const body = (await response.json()) as { result: { content: { text: string }[] } }
    expect(JSON.parse(body.result.content[0]?.text ?? '') as unknown).toMatchObject({
      results: [{ path: 'notes/pricing.md' }],
    })
  })

  it('sends an unauthenticated agent to OAuth discovery', async () => {
    const response = await rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, 'not-a-token')
    expect(response.status).toBe(401)
    expect(response.headers.get('www-authenticate')).toContain('resource_metadata')
  })

  it('lets an agent sign in with the owner key, under a name, and signs its writes', async () => {
    const token = await connectAgent({ name: 'Claude phone', access: 'write' })
    const listed = (await (
      await rpc({ jsonrpc: '2.0', id: 2, method: 'tools/list' }, token)
    ).json()) as { result: { tools: { name: string }[] } }
    expect(listed.result.tools.map((tool) => tool.name)).toContain('append_to_note')
    await rpc(
      {
        jsonrpc: '2.0',
        id: 3,
        method: 'tools/call',
        params: {
          name: 'append_to_note',
          arguments: { note: 'notes/pricing.md', markdown: 'from the phone' },
        },
      },
      token,
    )
    const feed = (await (
      await fetchWorker('/sync/changes?since=0', { headers: { authorization: `Bearer ${KEY}` } })
    ).json()) as { changes: { path: string; author: string | null }[] }
    expect(feed.changes.at(-1)).toMatchObject({ path: 'notes/pricing.md', author: 'Claude phone' })
  })

  it('lets a paired phone approve an agent with its own key', async () => {
    const owner = { authorization: `Bearer ${KEY}`, 'content-type': 'application/json' }
    const { code } = (await (
      await fetchWorker('/devices/pair', { method: 'POST', headers: owner })
    ).json()) as { code: string }
    const { key } = (await (
      await fetchWorker('/devices/claim', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ code, name: 'iPhone', kind: 'iphone' }),
      })
    ).json()) as { key: string }
    const token = await connectAgent({ name: 'From the phone', access: 'write', key })
    expect((await rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, token)).status).toBe(200)
  })

  it('keeps a read-only agent away from write tools', async () => {
    const token = await connectAgent({ name: 'Grok', access: 'read' })
    const listed = (await (
      await rpc({ jsonrpc: '2.0', id: 1, method: 'tools/list' }, token)
    ).json()) as { result: { tools: { name: string }[] } }
    expect(listed.result.tools.map((tool) => tool.name)).not.toContain('append_to_note')
    const refused = (await (
      await rpc(
        {
          jsonrpc: '2.0',
          id: 2,
          method: 'tools/call',
          params: {
            name: 'append_to_note',
            arguments: { note: 'notes/pricing.md', markdown: 'x' },
          },
        },
        token,
      )
    ).json()) as { result: { isError?: boolean } }
    expect(refused.result.isError).toBe(true)
  })

  describe('how long an agent stays connected', () => {
    const DAY = 24 * 60 * 60_000
    afterEach(() => {
      vi.useRealTimers()
    })

    it('keeps an agent that is used past its first month', async () => {
      vi.useFakeTimers({ toFake: ['Date'] })
      const agent = await signInAgent({ name: 'Claude', access: 'write' })
      for (let week = 1; week <= 8; week += 1) {
        vi.setSystemTime(Date.now() + 7 * DAY)
        const renewed = await refresh(agent)
        expect(renewed.status, `week ${week}`).toBe(200)
        const token = (await renewed.json()) as { refresh_token: string }
        agent.refreshToken = token.refresh_token
      }
    })

    it('keeps an agent left alone for two months and drops one left for four', async () => {
      // Day 44 is before the registration's own renewal, so it must outlive the rest that follows.
      vi.useFakeTimers({ toFake: ['Date'] })
      const rested = await signInAgent({ name: 'Rested', access: 'read' })
      const forgotten = await signInAgent({ name: 'Forgotten', access: 'read' })
      vi.setSystemTime(Date.now() + 44 * DAY)
      const renewed = await refresh(rested)
      expect(renewed.status).toBe(200)
      rested.refreshToken = ((await renewed.json()) as { refresh_token: string }).refresh_token
      vi.setSystemTime(Date.now() + 76 * DAY)
      expect((await refresh(rested)).status).toBe(200)
      expect((await refresh(forgotten)).status).toBe(400)
    })
  })

  it('lists connected agents for the owner and disconnects one', async () => {
    const token = await connectAgent({ name: 'ChatGPT', access: 'write' })
    expect((await fetchWorker('/agents')).status).toBe(401)
    const owner = { authorization: `Bearer ${KEY}` }
    const listed = (await (await fetchWorker('/agents', { headers: owner })).json()) as {
      agents: { id: string; name: string; access: string; host: string | null }[]
    }
    const chatgpt = listed.agents.find((agent) => agent.name === 'ChatGPT')
    // The host it signed in from, so the app knows it whatever it was named.
    expect(chatgpt).toMatchObject({ access: 'write', host: 'claude.ai' })
    const revoked = await fetchWorker(`/agents/${encodeURIComponent(chatgpt?.id ?? '')}`, {
      method: 'DELETE',
      headers: owner,
    })
    expect(revoked.status).toBe(204)
    expect((await rpc({ jsonrpc: '2.0', id: 1, method: 'ping' }, token)).status).toBe(401)
  })

  it('names a spent D1 allowance instead of crashing with 1101', async () => {
    const spent = new Proxy(env.DB, {
      get(target, prop) {
        if (prop === 'prepare') {
          return (sql: string) => {
            if (sql.includes('WHERE seq >')) {
              throw new Error('D1_ERROR: Exceeded maximum daily rows read: SQLITE_ERROR')
            }
            return target.prepare(sql)
          }
        }
        const value = Reflect.get(target, prop) as unknown
        return typeof value === 'function' ? (value as () => unknown).bind(target) : value
      },
    })
    const response = await worker.fetch(
      new Request(`${ORIGIN}/sync/changes?since=0`, {
        headers: { authorization: `Bearer ${KEY}` },
      }) as never,
      { ...env, DB: spent } as Env,
      ctx,
    )
    expect(response.status).toBe(503)
    expect(((await response.json()) as { error: string }).error).toMatch(/daily database allowance/)
  })

  it('reports its version publicly', async () => {
    const info = (await (await fetchWorker('/info')).json()) as { version: string }
    expect(info.version).toBe(WORKER_VERSION)
  })

  it('holds the version back for the seconds asked', async () => {
    const started = Date.now()
    expect((await fetchWorker('/info?wait=0.2')).status).toBe(200)
    expect(Date.now() - started).toBeGreaterThanOrEqual(190)
  })

  it('serves the Kore icon publicly, for favicon fetchers', async () => {
    for (const path of ['/icon.png', '/favicon.ico']) {
      const response = await fetchWorker(path)
      expect(response.status).toBe(200)
      expect(response.headers.get('content-type')).toBe('image/png')
      const bytes = new Uint8Array(await response.arrayBuffer())
      expect([...bytes.slice(1, 4)]).toEqual([0x50, 0x4e, 0x47])
    }
  })
})

describe('client registration', () => {
  const register = async (redirect: string) =>
    await fetchWorker('/oauth/register', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({
        client_name: 'x',
        redirect_uris: [redirect],
        token_endpoint_auth_method: 'none',
      }),
    })

  it('refuses non-https redirects and caps registrations per day', async () => {
    expect((await register('http://evil.example/cb')).status).toBe(400)
    let accepted = registered // the sign-in tests above registered these today
    for (let attempt = 0; attempt < MAX_REGISTRATIONS_PER_DAY + 2; attempt += 1) {
      if ((await register(REDIRECT)).status < 300) {
        accepted += 1
      }
    }
    expect(accepted).toBe(MAX_REGISTRATIONS_PER_DAY)
  })
})

describe('main module', () => {
  it('exports only entrypoints, as workerd requires', async () => {
    // workerd starts every named export as an entrypoint and fails on a constant.
    expect(Object.keys(await import('./worker')).sort()).toEqual(['VaultLive', 'default'])
  })
})

describe('devices', () => {
  const owner = { authorization: `Bearer ${KEY}`, 'content-type': 'application/json' }

  it('pairs a phone with a one-time code, whose key then syncs but cannot pair others', async () => {
    const pair = await fetchWorker('/devices/pair', { method: 'POST', headers: owner })
    expect(pair.status).toBe(200)
    const { code } = (await pair.json()) as { code: string }
    const claim = await fetchWorker('/devices/claim', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ code, name: 'iPhone', kind: 'iphone' }),
    })
    expect(claim.status).toBe(200)
    const { key, device } = (await claim.json()) as { key: string; device: { id: string } }
    const again = await fetchWorker('/devices/claim', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ code, name: 'iPhone', kind: 'iphone' }),
    })
    expect(again.status).toBe(410)

    const phone = { authorization: `Bearer ${key}` }
    expect((await fetchWorker('/sync/changes?since=0', { headers: phone })).status).toBe(200)
    expect((await fetchWorker('/devices/pair', { method: 'POST', headers: phone })).status).toBe(
      401,
    )
    expect((await fetchWorker('/agents', { headers: phone })).status).toBe(200)
    expect((await fetchWorker('/agents/a1', { method: 'DELETE', headers: phone })).status).toBe(401)
    const listed = (await (await fetchWorker('/devices', { headers: phone })).json()) as {
      devices: { id: string }[]
    }
    expect(listed.devices.map((entry) => entry.id)).toContain(device.id)

    const revoke = await fetchWorker(`/devices/${device.id}`, { method: 'DELETE', headers: owner })
    expect(revoke.status).toBe(204)
    expect((await fetchWorker('/sync/changes?since=0', { headers: phone })).status).toBe(401)
  })

  it('takes a paired phone’s push token, checks it, and gives it back', async () => {
    const pair = await fetchWorker('/devices/pair', { method: 'POST', headers: owner })
    const { code } = (await pair.json()) as { code: string }
    const { key } = (await (
      await fetchWorker('/devices/claim', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ code, name: 'Push phone', kind: 'iphone' }),
      })
    ).json()) as { key: string }
    const asPhone = { authorization: `Bearer ${key}`, 'content-type': 'application/json' }
    const give = (headers: Record<string, string>, body: unknown) =>
      fetchWorker('/devices/push-token', { method: 'POST', headers, body: JSON.stringify(body) })
    const target = { token: 'c'.repeat(64), env: 'production', topic: 'app.kore.native.proto' }
    expect((await give(asPhone, target)).status).toBe(204)
    expect((await give(asPhone, { ...target, env: 'beta' })).status).toBe(400)
    expect((await give(asPhone, { ...target, token: 'nope' })).status).toBe(400)
    expect((await give(asPhone, { ...target, topic: undefined })).status).toBe(400)
    // The owner key is no phone, and no key is nobody.
    expect((await give(owner, target)).status).toBe(401)
    expect((await give({ 'content-type': 'application/json' }, target)).status).toBe(401)
    const back = await fetchWorker('/devices/push-token', { method: 'DELETE', headers: asPhone })
    expect(back.status).toBe(204)
    const info = (await (await fetchWorker('/info')).json()) as { push: boolean }
    expect(info.push).toBe(false)
  })

  it('gives every device the layout a Mac published, and lets no phone change it', async () => {
    const join = async (kind: string) => {
      const { code } = (await (
        await fetchWorker('/devices/pair', { method: 'POST', headers: owner })
      ).json()) as { code: string }
      const { key } = (await (
        await fetchWorker('/devices/claim', {
          method: 'POST',
          headers: { 'content-type': 'application/json' },
          body: JSON.stringify({ code, name: kind, kind }),
        })
      ).json()) as { key: string }
      return { authorization: `Bearer ${key}`, 'content-type': 'application/json' }
    }
    const phone = await join('iphone')
    const mac = await join('mac')
    const layout = async () =>
      (
        (await (await fetchWorker('/sync/layout', { headers: phone })).json()) as {
          layout: VaultLayout
        }
      ).layout
    const publish = (headers: Record<string, string>, body: unknown) =>
      fetchWorker('/sync/layout', { method: 'PUT', headers, body: JSON.stringify(body) })
    expect(await layout()).toEqual(DEFAULT_VAULT_LAYOUT)
    const obsidian = {
      ...DEFAULT_VAULT_LAYOUT,
      attachmentFolder: 'Assets',
      newNoteFolder: 'Inbox',
      noteFileNames: 'title',
      obsidian: true,
    }
    expect((await publish(owner, { layout: obsidian })).status).toBe(204)
    expect(await layout()).toEqual(obsidian)
    // A phone has no `.obsidian/`: it never overwrites the vault's settings.
    expect((await publish(phone, { layout: DEFAULT_VAULT_LAYOUT })).status).toBe(403)
    expect((await publish(owner, { nope: true })).status).toBe(400)
    expect((await fetchWorker('/sync/layout')).status).toBe(401)
    // A Mac paired as a device publishes too; unknown fields fall back.
    expect((await publish(mac, { layout: { ...obsidian, noteFileNames: 'odd' } })).status).toBe(204)
    expect((await layout()).noteFileNames).toBe('slug')
    expect((await publish(owner, { layout: DEFAULT_VAULT_LAYOUT })).status).toBe(204)
  })

  it('lets a paired device disconnect itself, and only itself', async () => {
    const join = async (name: string) => {
      const pair = await fetchWorker('/devices/pair', { method: 'POST', headers: owner })
      const { code } = (await pair.json()) as { code: string }
      const claim = await fetchWorker('/devices/claim', {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify({ code, name, kind: 'iphone' }),
      })
      return (await claim.json()) as { key: string; device: { id: string } }
    }
    const phone = await join('iPhone')
    const ipad = await join('iPad')
    const asPhone = { authorization: `Bearer ${phone.key}` }

    const other = await fetchWorker(`/devices/${ipad.device.id}`, {
      method: 'DELETE',
      headers: asPhone,
    })
    expect(other.status).toBe(403)
    const self = await fetchWorker(`/devices/${phone.device.id}`, {
      method: 'DELETE',
      headers: asPhone,
    })
    expect(self.status).toBe(204)
    expect((await fetchWorker('/sync/changes?since=0', { headers: asPhone })).status).toBe(401)
    const listed = (await (await fetchWorker('/devices', { headers: owner })).json()) as {
      devices: { id: string }[]
    }
    expect(listed.devices.map((entry) => entry.id)).not.toContain(phone.device.id)
    expect(listed.devices.map((entry) => entry.id)).toContain(ipad.device.id)
    expect((await fetchWorker(`/devices/${ipad.device.id}`, { method: 'DELETE' })).status).toBe(401)
  })

  it('refuses a malformed claim and anonymous listing', async () => {
    const bad = await fetchWorker('/devices/claim', {
      method: 'POST',
      headers: { 'content-type': 'application/json' },
      body: JSON.stringify({ code: 'x', name: 'iPhone', kind: 'toaster' }),
    })
    expect(bad.status).toBe(400)
    expect((await fetchWorker('/devices')).status).toBe(401)
  })

  it('lets only the owner set the plan, which the storage line then follows', async () => {
    const put = (headers: Record<string, string>) =>
      fetchWorker('/storage/plan', {
        method: 'PUT',
        headers: { ...headers, 'content-type': 'application/json' },
        body: JSON.stringify({ plan: 'paid' }),
      })
    expect((await put({})).status).toBe(401)
    expect((await put(owner)).status).toBe(200)
    const listed = (await (await fetchWorker('/devices', { headers: owner })).json()) as {
      storage: { plan: string; limitBytes: number; usedBytes: number; parts: object }
    }
    expect(listed.storage).toMatchObject({ plan: 'paid', limitBytes: 10 * 1024 ** 3 })
    expect(listed.storage.usedBytes).toBeGreaterThan(0)
  })
})
