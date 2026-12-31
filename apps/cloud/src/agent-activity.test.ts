import { describe, expect, it } from 'vitest'
import {
  ACTIVITY_QUIET_MS,
  ACTIVITY_TAKEOVER_MS,
  ACTIVITY_UPDATE_EVERY_MS,
  AgentActivity,
  cleanActivityToken,
  type ActivityPush,
  type ActivitySend,
} from './agent-activity'
import { fakeD1 } from './d1-fake'
import { DeviceRegistry } from './devices'
import { PUSH_EVERY_MS, apnsConfig, type ApnsAnswer, type PushEnv } from './push'
import { NoteStore } from './store'

const START_A = 'a'.repeat(100)
const START_B = 'b'.repeat(100)
const UPDATE_A = 'c'.repeat(120)
const UPDATE_B = 'd'.repeat(120)
const TOPIC = 'app.kore.native.proto'
const LIVE_TOPIC = `${TOPIC}.push-type.liveactivity`

async function p8(): Promise<string> {
  const pair = (await crypto.subtle.generateKey({ name: 'ECDSA', namedCurve: 'P-256' }, true, [
    'sign',
  ])) as CryptoKeyPair
  const der = new Uint8Array(
    (await crypto.subtle.exportKey('pkcs8', pair.privateKey)) as ArrayBuffer,
  )
  return `-----BEGIN PRIVATE KEY-----\n${btoa(String.fromCharCode(...der))}\n-----END PRIVATE KEY-----\n`
}

/** A fake APNs: records each Live Activity push and answers what `answer` says for its token. */
function fakeApns(
  answer: (push: ActivityPush) => ApnsAnswer = () => ({ status: 200, reason: null }),
) {
  const sent: ActivityPush[] = []
  const send: ActivitySend = async (push) => {
    sent.push(push)
    return answer(push)
  }
  return { sent, send }
}

async function setup() {
  const clock = { now: Date.UTC(2026, 11, 18, 20) }
  const { binding } = fakeD1()
  await new NoteStore(binding).ensureSchema()
  const devices = new DeviceRegistry(binding, () => new Date(clock.now))
  const phone = (await devices.register('iPhone', 'iphone')).device
  const ipad = (await devices.register('iPad', 'ipad')).device
  const activity = new AgentActivity(binding, () => clock.now)
  const config = apnsConfig({ APNS_KEY: await p8(), APNS_KEY_ID: 'KEY123' })!
  const seconds = () => Math.floor(clock.now / 1000)
  const target = (token: string, env: PushEnv = 'production') => ({ token, env, topic: TOPIC })
  await activity.setToken(phone.id, 'start', target(START_A))
  /** The activity's own token, which the phone sends once the start has landed. */
  const activityUp = async (token = UPDATE_A) =>
    await activity.setToken(phone.id, 'update', target(token))
  const state = async (id: string) =>
    await binding
      .prepare(
        `SELECT activity_agent AS agent, activity_next AS next, activity_update_token AS updateToken,
           activity_start_token AS startToken FROM devices WHERE id = ?1`,
      )
      .bind(id)
      .first<{
        agent: string | null
        next: string | null
        updateToken: string | null
        startToken: string | null
      }>()
  return { clock, binding, phone, ipad, activity, config, seconds, target, state, activityUp }
}

describe('activity tokens', () => {
  it('are hex, 64 to 400 characters', () => {
    expect(cleanActivityToken(` ${'A'.repeat(300)} `)).toBe('a'.repeat(300))
    expect(cleanActivityToken('a'.repeat(63))).toBeNull()
    expect(cleanActivityToken('a'.repeat(401))).toBeNull()
    expect(cleanActivityToken('z'.repeat(80))).toBeNull()
    expect(cleanActivityToken(7)).toBeNull()
  })
})

describe('AgentActivity', () => {
  it('starts an activity on each phone with a start token, with exactly the contract’s push', async () => {
    const { clock, phone, ipad, activity, config, seconds, target } = await setup()
    await activity.setToken(ipad.id, 'start', target(START_B, 'sandbox'))
    const apns = fakeApns()
    await activity.record('Claude')
    expect(await activity.wake(config, apns.send)).toBe(clock.now + ACTIVITY_QUIET_MS)
    expect(apns.sent).toHaveLength(2)
    const toPhone = apns.sent.find((push) => push.token === START_A)!
    expect(toPhone).toMatchObject({
      host: 'api.push.apple.com',
      topic: LIVE_TOPIC,
      priority: 10,
    })
    expect(apns.sent.find((push) => push.token === START_B)?.host).toBe(
      'api.sandbox.push.apple.com',
    )
    expect(toPhone.body).toEqual({
      aps: {
        timestamp: seconds(),
        event: 'start',
        'input-push-token': 1,
        'attributes-type': 'AgentActivityAttributes',
        attributes: {},
        'content-state': { agent: 'Claude', startedAt: seconds(), lastAt: seconds() },
        'stale-date': seconds() + 180,
        alert: { title: 'Claude', body: 'Writing in your notes' },
      },
    })
    expect(phone.id).not.toBe(ipad.id)
  })

  it('starts nothing for a phone with no start token, or without a write', async () => {
    const { phone, ipad, activity, config, binding } = await setup()
    const apns = fakeApns()
    expect(await activity.wake(config, apns.send)).toBeNull()
    await activity.setToken(phone.id, 'start', null)
    await activity.record('Claude')
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(apns.sent).toEqual([])
    const row = await binding
      .prepare('SELECT activity_next FROM devices WHERE id = ?1')
      .bind(ipad.id)
      .first<{ activity_next: string | null }>()
    expect(row?.activity_next).toBeNull()
  })

  it('starts one activity per sitting, then updates every 60 s while the agent keeps writing', async () => {
    const { clock, activity, config, seconds, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    const startedAt = seconds()
    clock.now += 20_000
    await activity.record('Claude')
    // Written again, but not yet 60 s since the start: nothing is sent, the update is due.
    expect(await activity.wake(config, apns.send)).toBe(
      clock.now - 20_000 + ACTIVITY_UPDATE_EVERY_MS,
    )
    expect(apns.sent).toHaveLength(1)
    clock.now += ACTIVITY_UPDATE_EVERY_MS - 20_000
    expect(await activity.wake(config, apns.send)).toBe(clock.now - 40_000 + ACTIVITY_QUIET_MS)
    expect(apns.sent).toHaveLength(2)
    expect(apns.sent[1]).toMatchObject({
      token: UPDATE_A,
      topic: LIVE_TOPIC,
      priority: 5,
      body: {
        aps: {
          timestamp: seconds(),
          event: 'update',
          'content-state': { agent: 'Claude', startedAt, lastAt: startedAt + 20 },
          'stale-date': seconds() + 180,
        },
      },
    })
    expect(apns.sent[1]?.body.aps).not.toHaveProperty('alert')
    // A write that ends the second minute is not an update until a minute has passed again.
    clock.now += 10_000
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    expect(apns.sent).toHaveLength(2)
  })

  it('updates at once, after a short pause, when another agent takes over', async () => {
    const { clock, activity, config, state, phone, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    clock.now += 2_000
    await activity.record('ChatGPT')
    expect(await activity.wake(config, apns.send)).toBe(clock.now - 2_000 + ACTIVITY_TAKEOVER_MS)
    expect(apns.sent).toHaveLength(1)
    clock.now += ACTIVITY_TAKEOVER_MS
    await activity.wake(config, apns.send)
    expect(apns.sent).toHaveLength(2)
    expect(apns.sent[1]?.body.aps['content-state']).toMatchObject({ agent: 'ChatGPT' })
    expect((await state(phone.id))?.agent).toBe('ChatGPT')
  })

  it('ends 120 s after the last agent write, and the phone is ready for the next start', async () => {
    const { clock, activity, config, seconds, state, phone, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    const startedAt = seconds()
    clock.now += 30_000
    await activity.record('Claude')
    const lastAt = seconds()
    clock.now += ACTIVITY_QUIET_MS - 1_000
    await activity.wake(config, apns.send)
    expect(apns.sent).toHaveLength(2) // the start, and the update that was due
    clock.now += 1_000
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(apns.sent).toHaveLength(3)
    expect(apns.sent[2]).toMatchObject({ token: UPDATE_A, topic: LIVE_TOPIC, priority: 10 })
    expect(apns.sent[2]?.body).toEqual({
      aps: {
        timestamp: seconds(),
        event: 'end',
        'content-state': { agent: 'Claude', startedAt, lastAt },
        'dismissal-date': seconds(),
      },
    })
    expect(await state(phone.id)).toMatchObject({ agent: null, next: null, updateToken: null })
    // Nothing more until an agent writes again, and then it is a start.
    await activity.wake(config, apns.send)
    expect(apns.sent).toHaveLength(3)
    clock.now += 5_000
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    expect(apns.sent[3]?.body.aps).toMatchObject({ event: 'start' })
  })

  it('lets go of the activity after 120 s when no update token ever came', async () => {
    const { clock, activity, config, state, phone } = await setup()
    await activity.setToken(phone.id, 'update', null)
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    clock.now += 70_000
    await activity.record('Claude')
    await activity.wake(config, apns.send) // an update with nowhere to go
    clock.now += ACTIVITY_QUIET_MS
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(apns.sent).toHaveLength(1)
    expect((await state(phone.id))?.agent).toBeNull()
  })

  it('drops a start token Apple calls dead, and tries the phone no more', async () => {
    const { clock, activity, config, state, phone } = await setup()
    const apns = fakeApns(() => ({ status: 410, reason: 'Unregistered' }))
    await activity.record('Claude')
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(await state(phone.id)).toMatchObject({ startToken: null, agent: null, next: null })
    clock.now += 5_000
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    expect(apns.sent).toHaveLength(1)
  })

  it('treats a dead update token as an activity that is gone, ready for the next start', async () => {
    const { clock, activity, config, state, phone, activityUp } = await setup()
    let dead = false
    const apns = fakeApns(() =>
      dead ? { status: 400, reason: 'BadDeviceToken' } : { status: 200, reason: null },
    )
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    dead = true
    clock.now += ACTIVITY_UPDATE_EVERY_MS
    await activity.record('Claude')
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(await state(phone.id)).toMatchObject({ agent: null, updateToken: null, next: null })
    expect(apns.sent).toHaveLength(2)
    dead = false
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    expect(apns.sent[2]?.body.aps).toMatchObject({ event: 'start' })
  })

  it('tries a start that did not land again after 30 s, but not one that can never land', async () => {
    const { clock, activity, config } = await setup()
    let answer: ApnsAnswer = { status: 503, reason: 'ServiceUnavailable' }
    const apns = fakeApns(() => answer)
    await activity.record('Claude')
    expect(await activity.wake(config, apns.send)).toBe(clock.now + PUSH_EVERY_MS)
    answer = { status: 200, reason: null }
    clock.now += PUSH_EVERY_MS
    await activity.wake(config, apns.send)
    expect(apns.sent).toHaveLength(2)
    expect(apns.sent[1]?.body.aps).toMatchObject({ event: 'start' })
    // A refusal that would repeat is not tried again.
    const other = await setup()
    const refused = fakeApns(() => ({ status: 403, reason: 'InvalidProviderToken' }))
    await other.activity.record('Claude')
    expect(await other.activity.wake(other.config, refused.send)).toBeNull()
    other.clock.now += PUSH_EVERY_MS
    await other.activity.wake(other.config, refused.send)
    expect(refused.sent).toHaveLength(1)
  })

  it('never starts an activity for an agent that stopped writing before the push could land', async () => {
    const { clock, activity, config } = await setup()
    const apns = fakeApns(() => ({ status: 429, reason: 'TooManyRequests' }))
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    clock.now += ACTIVITY_QUIET_MS
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(apns.sent).toHaveLength(1)
  })

  it('keeps retrying an end that Apple could not take, then lets it go', async () => {
    const { clock, activity, config, state, phone, activityUp } = await setup()
    let down = false
    const apns = fakeApns(() =>
      down ? { status: 500, reason: 'InternalServerError' } : { status: 200, reason: null },
    )
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    down = true
    clock.now += ACTIVITY_QUIET_MS
    expect(await activity.wake(config, apns.send)).toBe(clock.now + PUSH_EVERY_MS)
    clock.now += 10 * 60_000
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(apns.sent).toHaveLength(2)
    expect((await state(phone.id))?.agent).toBeNull()
  })

  it('forgets both tokens, and a token that moved to another device takes the old row with it', async () => {
    const { activity, ipad, phone, state, target, activityUp } = await setup()
    await activityUp()
    await activity.setToken(ipad.id, 'start', target(START_A))
    expect(await state(phone.id)).toMatchObject({ startToken: null, updateToken: null })
    expect((await state(ipad.id))?.startToken).toBe(START_A)
    await activity.forget(ipad.id)
    expect(await state(ipad.id)).toMatchObject({ startToken: null, updateToken: null })
  })

  it('keeps driving the activity of a phone that paired again, from its new row only', async () => {
    const { clock, activity, config, state, phone, ipad, target, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    // The same phone pairs again as a new device and hands over its start token.
    await activity.setToken(ipad.id, 'start', target(START_A))
    expect(await state(phone.id)).toMatchObject({ agent: null, next: null, updateToken: null })
    expect(await state(ipad.id)).toMatchObject({ agent: 'Claude', updateToken: UPDATE_A })
    clock.now += ACTIVITY_QUIET_MS
    expect(await activity.wake(config, apns.send)).toBeNull()
    expect(apns.sent.map((push) => [push.token, push.body.aps['event']])).toEqual([
      [START_A, 'start'],
      [UPDATE_A, 'end'],
    ])
  })

  it('keeps the update token the new row already has when the start token follows it', async () => {
    const { activity, config, state, ipad, target, activityUp } = await setup()
    await activity.record('Claude')
    await activity.wake(config, fakeApns().send)
    await activityUp()
    await activity.setToken(ipad.id, 'update', target(UPDATE_B))
    await activity.setToken(ipad.id, 'start', target(START_A))
    expect(await state(ipad.id)).toMatchObject({ agent: 'Claude', updateToken: UPDATE_B })
  })

  it('leaves behind an update token of an activity that ended before the phone paired again', async () => {
    const { activity, state, ipad, target, activityUp } = await setup()
    await activityUp()
    await activity.record('Claude')
    await activity.setToken(ipad.id, 'start', target(START_A))
    expect(await state(ipad.id)).toMatchObject({ next: 'Claude', updateToken: null })
  })

  it('starts one activity on a phone that pairs again while the start is in flight', async () => {
    const { clock, activity, config, state, phone, ipad, target } = await setup()
    const sent: ActivityPush[] = []
    const send: ActivitySend = async (push) => {
      sent.push(push)
      if (sent.length === 1) {
        await activity.setToken(ipad.id, 'start', target(START_A))
      }
      return { status: 200, reason: null }
    }
    await activity.record('Claude')
    await activity.wake(config, send)
    expect(await state(phone.id)).toMatchObject({ agent: null, next: null })
    expect(await state(ipad.id)).toMatchObject({ agent: 'Claude', next: null })
    clock.now += PUSH_EVERY_MS
    await activity.wake(config, send)
    expect(sent).toHaveLength(1)
  })

  it('counts a start whose answer was lost as up: no second one, and the end reaches it', async () => {
    const { clock, activity, config, activityUp } = await setup()
    const sent: ActivityPush[] = []
    let lost = true
    const send: ActivitySend = async (push) => {
      sent.push(push)
      if (lost) {
        throw new Error('connection lost')
      }
      return { status: 200, reason: null }
    }
    await activity.record('Claude')
    expect(await activity.wake(config, send)).toBe(clock.now + ACTIVITY_QUIET_MS)
    lost = false
    await activityUp()
    clock.now += ACTIVITY_QUIET_MS
    await activity.wake(config, send)
    expect(sent.map((push) => [push.token, push.body.aps['event']])).toEqual([
      [START_A, 'start'],
      [UPDATE_A, 'end'],
    ])
  })

  it('keeps a write that lands while the end is in flight, and starts the next activity on it', async () => {
    const { clock, activity, config, state, phone, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    clock.now += ACTIVITY_QUIET_MS
    const ending: ActivitySend = async (push) => {
      apns.sent.push(push)
      clock.now += 500
      await activity.record('ChatGPT')
      return { status: 200, reason: null }
    }
    expect(await activity.wake(config, ending)).toBeNull()
    expect(await state(phone.id)).toMatchObject({ agent: null, next: 'ChatGPT', updateToken: null })
    await activity.wake(config, apns.send)
    expect(apns.sent.at(-1)?.body.aps).toMatchObject({
      event: 'start',
      'content-state': { agent: 'ChatGPT' },
    })
  })

  it('keeps a write that lands while a dead update token is found out', async () => {
    const { clock, activity, config, state, phone, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    clock.now += ACTIVITY_UPDATE_EVERY_MS
    await activity.record('Claude')
    const dying: ActivitySend = async () => {
      clock.now += 500
      await activity.record('ChatGPT')
      return { status: 410, reason: 'Unregistered' }
    }
    await activity.wake(config, dying)
    expect(await state(phone.id)).toMatchObject({ agent: null, next: 'ChatGPT' })
  })

  it('holds a takeover until the update token comes, instead of marking it shown', async () => {
    const { clock, activity, config, state, phone, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    clock.now += ACTIVITY_TAKEOVER_MS
    await activity.record('ChatGPT')
    expect(await activity.wake(config, apns.send)).toBe(clock.now + PUSH_EVERY_MS)
    expect(await state(phone.id)).toMatchObject({ agent: 'Claude', next: 'ChatGPT' })
    await activityUp()
    clock.now += PUSH_EVERY_MS
    await activity.wake(config, apns.send)
    expect(apns.sent).toHaveLength(2)
    expect(apns.sent[1]).toMatchObject({ token: UPDATE_A })
    expect(apns.sent[1]?.body.aps['content-state']).toMatchObject({ agent: 'ChatGPT' })
    expect(await state(phone.id)).toMatchObject({ agent: 'ChatGPT', next: null })
  })

  it('drops an update token left from an ended activity before the next one starts', async () => {
    const { clock, activity, config, state, phone, activityUp } = await setup()
    const apns = fakeApns()
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    await activityUp()
    clock.now += ACTIVITY_QUIET_MS
    await activity.wake(config, apns.send) // the end
    // A late post of the ended activity's token lands after the end.
    await activityUp(UPDATE_B)
    clock.now += 5_000
    await activity.record('Claude')
    await activity.wake(config, apns.send) // the next start
    expect((await state(phone.id))?.updateToken).toBeNull()
    clock.now += ACTIVITY_UPDATE_EVERY_MS
    await activity.record('Claude')
    await activity.wake(config, apns.send)
    expect(apns.sent.filter((push) => push.token === UPDATE_B)).toEqual([])
    expect(await state(phone.id)).toMatchObject({ agent: 'Claude' })
  })
})
