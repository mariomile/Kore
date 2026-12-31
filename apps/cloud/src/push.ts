/**
 * Silent push to paired iPhones (Worker 0.9.4), so a note written anywhere
 * reaches a phone whose app is closed. A phone hands its APNs device token
 * over with `POST /devices/push-token`; after every write the Worker sends
 * each other phone with a token one background push (`content-available`,
 * no alert), and the app pulls on it. Off until the owner gives the Worker
 * an APNs key (secrets `APNS_KEY` and `APNS_KEY_ID`).
 *
 * - **One push per burst**: a write marks the other phones as behind, and
 *   the live Durable Object pushes them a second later (`live.ts`), with the
 *   feed's `seq` so a phone already there skips the pull.
 * - **At most one push per phone every {@link PUSH_EVERY_MS}**: Apple
 *   throttles background pushes. A phone held back gets a trailing push
 *   once its time comes, so the last write of a burst still arrives.
 * - **A token Apple calls dead is dropped** (410, or 400 `BadDeviceToken`),
 *   so a reinstalled or removed app is not pushed again.
 * - **No write waits on Apple**: the push runs after the response.
 */

/** The APNs settings, from the Worker's secrets; null while push is off. */
export interface ApnsConfig {
  /** The `.p8` auth key's PEM text. */
  key: string
  keyId: string
  teamId: string
  /** The bundle id for a phone that gave none (`APNS_TOPIC`, default Kore Native's). */
  topic: string
  /** `APNS_HOST`: one server for every push, for a local fake APNs. */
  host?: string
}

export type PushEnv = 'sandbox' | 'production'

/** What one push to APNs answered: its HTTP status and Apple's reason, if any. */
export interface ApnsAnswer {
  status: number
  reason: string | null
}

/** Sends one push; the Worker's own uses `fetch` (tests pass a fake APNs). */
export type ApnsSend = (push: {
  host: string
  token: string
  jwt: string
  topic: string
  /** The feed's newest `seq`: a phone already there skips the pull. */
  seq: number
}) => Promise<ApnsAnswer>

/** Kore's Apple team, the default when `APNS_TEAM_ID` is not set. */
const KORE_TEAM_ID = 'ZQG9377GFQ'

/** Kore Native on iPhone, for a phone that named no topic. */
const KORE_NATIVE_TOPIC = 'app.kore.native.proto'

/** The shortest gap between two pushes to one phone. */
export const PUSH_EVERY_MS = 30_000

/** Apple wants a token refreshed between 20 and 60 minutes. */
const JWT_LIFETIME_MS = 50 * 60_000

const APNS_HOST: Record<PushEnv, string> = {
  production: 'api.push.apple.com',
  sandbox: 'api.sandbox.push.apple.com',
}

/** A device token as iOS hands it out: hex, 64 characters today, room for longer. */
const TOKEN = /^[0-9a-f]{64,200}$/

/** A bundle id. */
const TOPIC = /^[a-z0-9-]+(?:\.[a-z0-9-]+)+$/i

/** A bundle id as the phone sent it, or null when it is not one. */
export function cleanPushTopic(value: unknown): string | null {
  return typeof value === 'string' && value.length <= 155 && TOPIC.test(value) ? value : null
}

export function apnsConfig(env: {
  APNS_KEY?: string
  APNS_KEY_ID?: string
  APNS_TEAM_ID?: string
  APNS_TOPIC?: string
  APNS_HOST?: string
}): ApnsConfig | null {
  if (!env.APNS_KEY || !env.APNS_KEY_ID) {
    return null
  }
  return {
    key: env.APNS_KEY,
    keyId: env.APNS_KEY_ID,
    teamId: env.APNS_TEAM_ID || KORE_TEAM_ID,
    topic: env.APNS_TOPIC || KORE_NATIVE_TOPIC,
    ...(env.APNS_HOST ? { host: env.APNS_HOST } : {}),
  }
}

/** A token as the phone sent it, lowercased, or null when it is not one. */
export function cleanPushToken(value: unknown): string | null {
  if (typeof value !== 'string') {
    return null
  }
  const token = value.trim().toLowerCase()
  return TOKEN.test(token) ? token : null
}

export function isPushEnv(value: unknown): value is PushEnv {
  return value === 'sandbox' || value === 'production'
}

function base64url(bytes: ArrayBuffer | Uint8Array): string {
  const view = bytes instanceof Uint8Array ? bytes : new Uint8Array(bytes)
  let text = ''
  for (const byte of view) {
    text += String.fromCharCode(byte)
  }
  return btoa(text).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/, '')
}

function pemBytes(pem: string): Uint8Array<ArrayBuffer> {
  const body = pem.replaceAll(/-----[^-]+-----/g, '').replaceAll(/\s+/g, '')
  return Uint8Array.from(atob(body), (char) => char.charCodeAt(0))
}

const signed = new Map<string, { jwt: string; at: number }>()

/** The provider token APNs wants (ES256 over the `.p8` key), reused while it is fresh. */
export async function apnsJwt(config: ApnsConfig, now: number): Promise<string> {
  const cached = signed.get(config.keyId)
  if (cached !== undefined && now - cached.at < JWT_LIFETIME_MS) {
    return cached.jwt
  }
  const key = await crypto.subtle.importKey(
    'pkcs8',
    pemBytes(config.key),
    { name: 'ECDSA', namedCurve: 'P-256' },
    false,
    ['sign'],
  )
  const encode = (part: unknown) => base64url(new TextEncoder().encode(JSON.stringify(part)))
  const unsigned = `${encode({ alg: 'ES256', kid: config.keyId })}.${encode({
    iss: config.teamId,
    iat: Math.floor(now / 1000),
  })}`
  const signature = await crypto.subtle.sign(
    { name: 'ECDSA', hash: 'SHA-256' },
    key,
    new TextEncoder().encode(unsigned),
  )
  const jwt = `${unsigned}.${base64url(signature)}`
  signed.set(config.keyId, { jwt, at: now })
  return jwt
}

/** One push to APNs, as it goes over the wire. */
export interface ApnsRequest {
  host: string
  token: string
  jwt: string
  /** The `apns-push-type` header: `background`, `liveactivity`. */
  pushType: string
  topic: string
  priority: 5 | 10
  /** The `apns-expiration` header, Unix seconds: APNs stores the push until then. */
  expiration?: number
  body: unknown
}

/** One push over APNs' HTTP/2 API. */
export async function postToApns(push: ApnsRequest): Promise<ApnsAnswer> {
  const origin = push.host.includes('://') ? push.host : `https://${push.host}`
  const response = await fetch(`${origin}/3/device/${push.token}`, {
    method: 'POST',
    headers: {
      authorization: `bearer ${push.jwt}`,
      'apns-push-type': push.pushType,
      'apns-priority': String(push.priority),
      'apns-topic': push.topic,
      ...(push.expiration === undefined ? {} : { 'apns-expiration': String(push.expiration) }),
    },
    body: JSON.stringify(push.body),
  })
  const reason = response.ok
    ? null
    : (((await response.json().catch(() => null)) as { reason?: string } | null)?.reason ?? null)
  return { status: response.status, reason }
}

/** One background push over APNs' HTTP/2 API. */
export const sendWithFetch: ApnsSend = async ({ host, token, jwt, topic, seq }) =>
  await postToApns({
    host,
    token,
    jwt,
    pushType: 'background',
    topic,
    priority: 5,
    body: { aps: { 'content-available': 1 }, kore: { seq } },
  })

/** The APNs server a token's push goes to: the config's own (a fake APNs), else its environment's. */
export function apnsHostFor(config: ApnsConfig, env: PushEnv): string {
  return config.host ?? APNS_HOST[env] ?? APNS_HOST.production
}

/** Whether Apple says the token will never work again. */
export function isDeadToken(answer: ApnsAnswer): boolean {
  return (
    answer.status === 410 ||
    (answer.status === 400 &&
      (answer.reason === 'BadDeviceToken' || answer.reason === 'DeviceTokenNotForTopic'))
  )
}

/**
 * Whether a push that did not land is worth sending again: the network or
 * APNs failed for now (no answer, 429, 5xx). Anything else, such as a bad
 * provider key, would fail the same way every time.
 */
export function isRetryable(answer: ApnsAnswer): boolean {
  return answer.status === 0 || answer.status === 429 || answer.status >= 500
}

/** A phone's push settings, as `POST /devices/push-token` gives them. */
export interface PushTarget {
  token: string
  env: PushEnv
  /** The app's bundle id (Kore Native on iPhone, later on Mac). */
  topic: string
}

/**
 * The push tokens on the `devices` table: storing them, marking who missed
 * a write, and pushing those phones.
 */
export class PushRegistry {
  readonly #db: D1Database
  readonly #now: () => number

  constructor(db: D1Database, now: () => number = Date.now) {
    this.#db = db
    this.#now = now
  }

  /**
   * Give `deviceId` a push target, or with null take its token away. Where its pushes go
   * stays: the phone's Live Activity tokens use it too (`agent-activity.ts`).
   */
  async setTarget(deviceId: string, target: PushTarget | null): Promise<void> {
    // One phone, one token: a token that moved to another device row leaves the old one.
    if (target !== null) {
      await this.#db
        .prepare('UPDATE devices SET push_token = NULL WHERE push_token = ?1 AND id <> ?2')
        .bind(target.token, deviceId)
        .run()
    }
    await this.#db
      .prepare(
        `UPDATE devices SET push_token = ?1, push_env = COALESCE(?2, push_env),
           push_topic = COALESCE(?3, push_topic), push_sent_at = NULL, push_pending = 0 WHERE id = ?4`,
      )
      .bind(target?.token ?? null, target?.env ?? null, target?.topic ?? null, deviceId)
      .run()
  }

  /** Mark every phone with a token but the writer (`device:<id>`) as having missed a write. */
  async markPending(writer: string | null): Promise<void> {
    const except = writer?.startsWith('device:') === true ? writer.slice('device:'.length) : ''
    await this.#db
      .prepare(
        'UPDATE devices SET push_pending = 1 WHERE push_token IS NOT NULL AND push_pending = 0 AND id <> ?1',
      )
      .bind(except)
      .run()
  }

  /**
   * Push every phone that missed a write and was not pushed in the last
   * {@link PUSH_EVERY_MS}; returns when the next one held back by that limit
   * is due (a trailing push, so a burst's last write is never left behind),
   * or null when none is.
   */
  async wake(config: ApnsConfig, send: ApnsSend): Promise<number | null> {
    const now = this.#now()
    const { results } = await this.#db
      .prepare(
        `SELECT id, push_token, push_env, push_topic, push_sent_at FROM devices
         WHERE push_token IS NOT NULL AND push_pending = 1`,
      )
      .all<{
        id: string
        push_token: string
        push_env: PushEnv
        push_topic: string | null
        push_sent_at: string | null
      }>()
    let next: number | null = null
    const due = results.filter((device) => {
      const at = device.push_sent_at === null ? 0 : Date.parse(device.push_sent_at) + PUSH_EVERY_MS
      if (at > now) {
        next = next === null ? at : Math.min(next, at)
        return false
      }
      return true
    })
    if (due.length === 0) {
      return next
    }
    const jwt = await apnsJwt(config, now)
    const seq =
      (
        await this.#db
          .prepare("SELECT value FROM counters WHERE name = 'seq'")
          .first<{ value: number }>()
      )?.value ?? 0
    const sentAt = new Date(now).toISOString()
    await Promise.all(
      due.map(async (device) => {
        await this.#db
          .prepare('UPDATE devices SET push_sent_at = ?1, push_pending = 0 WHERE id = ?2')
          .bind(sentAt, device.id)
          .run()
        const answer = await send({
          host: apnsHostFor(config, device.push_env),
          token: device.push_token,
          jwt,
          topic: device.push_topic ?? config.topic,
          seq,
        }).catch(() => ({ status: 0, reason: null }))
        if (isDeadToken(answer)) {
          await this.#dropToken(device.id, device.push_token)
        } else if (isRetryable(answer)) {
          // Not delivered: still behind, tried again once the limit lets it.
          await this.#db
            .prepare('UPDATE devices SET push_pending = 1 WHERE id = ?1 AND push_token = ?2')
            .bind(device.id, device.push_token)
            .run()
          const retry = now + PUSH_EVERY_MS
          next = next === null ? retry : Math.min(next, retry)
        }
      }),
    )
    return next
  }

  /** Take away a token APNs called dead, unless the phone has sent a new one since. */
  async #dropToken(deviceId: string, token: string): Promise<void> {
    await this.#db
      .prepare(
        `UPDATE devices SET push_token = NULL, push_sent_at = NULL, push_pending = 0
         WHERE id = ?1 AND push_token = ?2`,
      )
      .bind(deviceId, token)
      .run()
  }
}
