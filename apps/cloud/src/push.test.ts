import { describe, expect, it } from 'vitest'
import { fakeD1 } from './d1-fake'
import { DeviceRegistry } from './devices'
import {
  PUSH_EVERY_MS,
  PushRegistry,
  apnsConfig,
  apnsJwt,
  cleanPushToken,
  cleanPushTopic,
  type ApnsAnswer,
  type ApnsSend,
} from './push'
import { NoteStore } from './store'

const TOKEN_A = 'a'.repeat(64)
const TOKEN_B = 'b'.repeat(64)
const TOPIC = 'app.kore.native.proto'

async function p8(): Promise<{ pem: string; publicKey: CryptoKey }> {
  const pair = (await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, [
    'sign',
    'verify',
  ])) as CryptoKeyPair
  const der = new Uint8Array(
    (await crypto.subtle.exportKey('pkcs8', pair.privateKey)) as ArrayBuffer,
  )
  const body = btoa(String.fromCharCode(...der))
  return {
    pem: `-----BEGIN PRIVATE KEY-----\n${body}\n-----END PRIVATE KEY-----\n`,
    publicKey: pair.publicKey,
  }
}

/** A fake APNs: records each push and answers what `answer` says for its token. */
function fakeApns(answer: (token: string) => ApnsAnswer = () => ({ status: 200, reason: null })) {
  const sent: Parameters<ApnsSend>[0][] = []
  const send: ApnsSend = async (push) => {
    sent.push(push)
    return answer(push.token)
  }
  return { sent, send }
}

async function setup() {
  const clock = { now: Date.UTC(2026, 11, 18, 20) }
  const { binding } = fakeD1()
  await new NoteStore(binding).ensureSchema()
  const devices = new DeviceRegistry(binding, () => new Date(clock.now))
  const phone = (await devices.register('iPhone', 'iphone')).device
  const ipad = (await devices.register('iPad', 'iphone')).device
  const pushes = new PushRegistry(binding, () => clock.now)
  const { pem, publicKey } = await p8()
  const config = apnsConfig({ APNS_KEY: pem, APNS_KEY_ID: 'KEY123' })!
  return { clock, binding, phone, ipad, pushes, config, publicKey }
}

describe('push settings', () => {
  it('is off without a key, and fills in Kore’s team and app', () => {
    expect(apnsConfig({})).toBeNull()
    expect(apnsConfig({ APNS_KEY: 'k' })).toBeNull()
    expect(apnsConfig({ APNS_KEY: 'k', APNS_KEY_ID: 'id' })).toEqual({
      key: 'k',
      keyId: 'id',
      teamId: 'ZQG9377GFQ',
      topic: TOPIC,
    })
  })

  it('accepts only real tokens and bundle ids', () => {
    expect(cleanPushToken(` ${'A'.repeat(64)} `)).toBe(TOKEN_A)
    expect(cleanPushToken('abc')).toBeNull()
    expect(cleanPushToken(42)).toBeNull()
    expect(cleanPushTopic('app.kore.native.mac')).toBe('app.kore.native.mac')
    expect(cleanPushTopic('nodots')).toBeNull()
    expect(cleanPushTopic('a.b/c')).toBeNull()
  })

  it('signs an ES256 provider token APNs can verify', async () => {
    const { config, publicKey, clock } = await setup()
    const jwt = await apnsJwt(config, clock.now)
    const [header, claims, signature] = jwt.split('.') as [string, string, string]
    const decode = (part: string) =>
      Uint8Array.from(atob(part.replaceAll('-', '+').replaceAll('_', '/')), (c) => c.charCodeAt(0))
    expect(JSON.parse(new TextDecoder().decode(decode(header)))).toEqual({
      alg: 'ES256',
      kid: 'KEY123',
    })
    expect(JSON.parse(new TextDecoder().decode(decode(claims)))).toEqual({
      iss: 'ZQG9377GFQ',
      iat: Math.floor(clock.now / 1000),
    })
    const valid = await crypto.subtle.verify(
      { name: 'ECDSA', hash: 'SHA-256' },
      publicKey,
      decode(signature),
      new TextEncoder().encode(`${header}.${claims}`),
    )
    expect(valid).toBe(true)
  })
})

describe('PushRegistry', () => {
  it('pushes every phone that missed a write but never the one that made it', async () => {
    const { phone, ipad, pushes, config } = await setup()
    await pushes.setTarget(phone.id, { token: TOKEN_A, env: 'production', topic: TOPIC })
    await pushes.setTarget(ipad.id, { token: TOKEN_B, env: 'sandbox', topic: 'app.kore.other' })
    const apns = fakeApns()
    await pushes.markPending(`device:${phone.id}`)
    expect(await pushes.wake(config, apns.send)).toBeNull()
    expect(apns.sent).toEqual([
      expect.objectContaining({
        host: 'api.sandbox.push.apple.com',
        token: TOKEN_B,
        topic: 'app.kore.other',
        seq: 0,
      }),
    ])
    // Nothing missed since: nothing to push.
    await pushes.wake(config, apns.send)
    expect(apns.sent).toHaveLength(1)
  })

  it('holds a second push for 30 s, then sends one trailing push for the whole burst', async () => {
    const { clock, phone, pushes, config } = await setup()
    await pushes.setTarget(phone.id, { token: TOKEN_A, env: 'production', topic: TOPIC })
    const apns = fakeApns()
    await pushes.markPending(null)
    await pushes.wake(config, apns.send)
    clock.now += 5_000
    await pushes.markPending(null)
    await pushes.markPending('owner:kore-mac')
    expect(await pushes.wake(config, apns.send)).toBe(clock.now - 5_000 + PUSH_EVERY_MS)
    expect(apns.sent).toHaveLength(1)
    clock.now += PUSH_EVERY_MS
    expect(await pushes.wake(config, apns.send)).toBeNull()
    expect(apns.sent).toHaveLength(2)
  })

  it('drops a token Apple says is dead, and a token that moved to another device', async () => {
    const { phone, ipad, pushes, config, binding } = await setup()
    await pushes.setTarget(phone.id, { token: TOKEN_A, env: 'production', topic: TOPIC })
    await pushes.setTarget(ipad.id, { token: TOKEN_B, env: 'production', topic: TOPIC })
    const apns = fakeApns((token) =>
      token === TOKEN_A ? { status: 410, reason: 'Unregistered' } : { status: 200, reason: null },
    )
    await pushes.markPending(null)
    await pushes.wake(config, apns.send)
    const tokens = async () =>
      (
        await binding.prepare('SELECT id, push_token FROM devices ORDER BY name').all<{
          id: string
          push_token: string | null
        }>()
      ).results
    expect(await tokens()).toEqual([
      { id: ipad.id, push_token: TOKEN_B },
      { id: phone.id, push_token: null },
    ])
    await pushes.setTarget(phone.id, { token: TOKEN_B, env: 'production', topic: TOPIC })
    expect(await tokens()).toEqual([
      { id: ipad.id, push_token: null },
      { id: phone.id, push_token: TOKEN_B },
    ])
  })

  it('tries a push that did not land again after 30 s, but not one that can never land', async () => {
    const { clock, phone, ipad, pushes, config } = await setup()
    await pushes.setTarget(phone.id, { token: TOKEN_A, env: 'production', topic: TOPIC })
    await pushes.setTarget(ipad.id, { token: TOKEN_B, env: 'production', topic: TOPIC })
    let down = true
    const apns = fakeApns((token) =>
      token === TOKEN_B
        ? { status: 403, reason: 'InvalidProviderToken' }
        : down
          ? { status: 503, reason: 'ServiceUnavailable' }
          : { status: 200, reason: null },
    )
    await pushes.markPending(null)
    expect(await pushes.wake(config, apns.send)).toBe(clock.now + PUSH_EVERY_MS)
    down = false
    clock.now += PUSH_EVERY_MS
    expect(await pushes.wake(config, apns.send)).toBeNull()
    expect(apns.sent.map((push) => push.token)).toEqual([TOKEN_A, TOKEN_B, TOKEN_A])
    clock.now += PUSH_EVERY_MS
    await pushes.wake(config, apns.send)
    expect(apns.sent).toHaveLength(3)
  })

  it('keeps a new token the phone sent while Apple called its old one dead', async () => {
    const { phone, pushes, config, binding } = await setup()
    await pushes.setTarget(phone.id, { token: TOKEN_A, env: 'production', topic: TOPIC })
    await pushes.markPending(null)
    await pushes.wake(config, async () => {
      await pushes.setTarget(phone.id, { token: TOKEN_B, env: 'production', topic: TOPIC })
      return { status: 410, reason: 'Unregistered' }
    })
    const row = await binding
      .prepare('SELECT push_token FROM devices WHERE id = ?1')
      .bind(phone.id)
      .first<{ push_token: string | null }>()
    expect(row?.push_token).toBe(TOKEN_B)
  })

  it('never pushes a phone whose token was taken back', async () => {
    const { phone, pushes, config } = await setup()
    await pushes.setTarget(phone.id, { token: TOKEN_A, env: 'production', topic: TOPIC })
    await pushes.setTarget(phone.id, null)
    const apns = fakeApns()
    await pushes.markPending(null)
    await pushes.wake(config, apns.send)
    expect(apns.sent).toEqual([])
  })
})
