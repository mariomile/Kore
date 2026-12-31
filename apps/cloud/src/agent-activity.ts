/**
 * An agent at work, on the iPhone's Dynamic Island with the app closed
 * (Worker 0.28.0). While an outside agent (Claude, ChatGPT) writes over MCP,
 * each phone that handed over a Live Activity start token gets one push that
 * starts an activity; the pushes that follow keep it current and end it.
 *
 * - **Start**: an agent's write starts an activity on every phone with a
 *   start token and none running. One per sitting: it runs until the agent
 *   has been quiet for {@link ACTIVITY_QUIET_MS}.
 * - **Update**: another agent taking over, or {@link ACTIVITY_UPDATE_EVERY_MS}
 *   since the last push while the agent keeps writing, goes to the update
 *   token the activity sent. Low priority: it does not spend Apple's budget.
 * - **End**: {@link ACTIVITY_QUIET_MS} with no agent write ends it, and the
 *   phone is ready for the next start.
 * - **Nothing from the vault travels**: a payload holds the agent's name and
 *   times, never a path, a title or a word of a note.
 * - Only an agent's write counts: the owner's devices, connectors and
 *   imports never start one. Off without an APNs key, and no write waits on
 *   Apple: the Durable Object's alarm sends (`live.ts`).
 */

import {
  apnsHostFor,
  apnsJwt,
  isDeadToken,
  isRetryable,
  postToApns,
  PUSH_EVERY_MS,
  cleanPushTopic,
  type ApnsAnswer,
  type ApnsConfig,
  type PushEnv,
} from './push'

/** How long without an agent write before the activity ends. */
export const ACTIVITY_QUIET_MS = 120_000

/** The shortest gap between two updates while the same agent keeps writing. */
export const ACTIVITY_UPDATE_EVERY_MS = 60_000

/** The shortest gap before another agent's name replaces the one shown. */
export const ACTIVITY_TAKEOVER_MS = 10_000

/** How long after a push the system marks the activity out of date. */
export const ACTIVITY_STALE_S = 180

/** An activity whose end Apple keeps refusing is let go after this long. */
const ACTIVITY_GIVE_UP_MS = 600_000

/** The attributes type the iPhone app declares. */
const ATTRIBUTES_TYPE = 'AgentActivityAttributes'

/** The line under the agent's name when the activity starts. */
const START_BODY = 'Writing in your notes'

/** An ActivityKit token: hex, longer than a device token's. */
const ACTIVITY_TOKEN = /^[0-9a-f]{64,400}$/

/** An activity token as the phone sent it, lowercased, or null when it is not one. */
export function cleanActivityToken(value: unknown): string | null {
  if (typeof value !== 'string') {
    return null
  }
  const token = value.trim().toLowerCase()
  return ACTIVITY_TOKEN.test(token) ? token : null
}

/** Which of a phone's two ActivityKit tokens a body carries. */
export type ActivityTokenKind = 'start' | 'update'

export function isActivityTokenKind(value: unknown): value is ActivityTokenKind {
  return value === 'start' || value === 'update'
}

/** One ActivityKit token and where it works, as `POST /devices/activity-token` gives it. */
export interface ActivityTarget {
  token: string
  env: PushEnv
  /** The app's bundle id. */
  topic: string
}

/** What the activity shows. Nothing from the vault, ever. */
export interface ActivityState {
  agent: string
  /** Unix seconds. */
  startedAt: number
  /** Unix seconds. */
  lastAt: number
}

/** The `aps` of one Live Activity push. */
export interface ActivityPayload {
  aps: Record<string, unknown>
}

/** One Live Activity push to APNs. */
export interface ActivityPush {
  host: string
  token: string
  jwt: string
  /** `<bundle id>.push-type.liveactivity`. */
  topic: string
  priority: 5 | 10
  body: ActivityPayload
}

/** Sends one Live Activity push; the Worker's own uses `fetch` (tests pass a fake APNs). */
export type ActivitySend = (push: ActivityPush) => Promise<ApnsAnswer>

export const activityWithFetch: ActivitySend = async (push) =>
  await postToApns({
    host: push.host,
    token: push.token,
    jwt: push.jwt,
    pushType: 'liveactivity',
    topic: push.topic,
    priority: push.priority,
    body: push.body,
  })

function seconds(ms: number): number {
  return Math.floor(ms / 1000)
}

function stateAt(agent: string, startedAt: number, lastAt: number): ActivityState {
  return { agent, startedAt: seconds(startedAt), lastAt: seconds(lastAt) }
}

/**
 * The push that starts the activity. iOS needs the alert, and 18 and later
 * need `input-push-token` to send back the activity's own token.
 */
export function startPayload(state: ActivityState, now: number): ActivityPayload {
  return {
    aps: {
      timestamp: seconds(now),
      event: 'start',
      'input-push-token': 1,
      'attributes-type': ATTRIBUTES_TYPE,
      attributes: {},
      'content-state': state,
      'stale-date': seconds(now) + ACTIVITY_STALE_S,
      alert: { title: state.agent, body: START_BODY },
    },
  }
}

/** The push that keeps the activity current. */
export function updatePayload(state: ActivityState, now: number): ActivityPayload {
  return {
    aps: {
      timestamp: seconds(now),
      event: 'update',
      'content-state': state,
      'stale-date': seconds(now) + ACTIVITY_STALE_S,
    },
  }
}

/** The push that ends the activity, taking it off the screen now. */
export function endPayload(state: ActivityState, now: number): ActivityPayload {
  return {
    aps: {
      timestamp: seconds(now),
      event: 'end',
      'content-state': state,
      'dismissal-date': seconds(now),
    },
  }
}

/** Every Live Activity column of a device row, emptied: it shows nothing and can reach nothing. */
const CLEAR_ACTIVITY = `activity_start_token = NULL, activity_start_env = NULL,
  activity_start_topic = NULL, activity_update_token = NULL, activity_update_env = NULL,
  activity_update_topic = NULL, activity_agent = NULL, activity_next = NULL,
  activity_started_at = NULL, activity_pushed_at = NULL, activity_last_at = NULL`

/**
 * What the row `old` was showing or about to, with the token that reaches it: only that
 * of a running activity (one left over reaches nothing), and never over one the phone
 * has already given the new row.
 */
const TAKE_ACTIVITY = [
  ...['token', 'env', 'topic'].map(
    (part) => `activity_update_${part} = CASE
      WHEN devices.activity_update_token IS NULL AND old.activity_agent IS NOT NULL
      THEN old.activity_update_${part} ELSE devices.activity_update_${part} END`,
  ),
  ...['agent', 'next', 'started_at', 'pushed_at', 'last_at'].map(
    (part) => `activity_${part} = old.activity_${part}`,
  ),
].join(', ')

interface ActivityRow {
  id: string
  activity_start_token: string | null
  activity_start_env: PushEnv | null
  activity_start_topic: string | null
  activity_update_token: string | null
  activity_update_env: PushEnv | null
  activity_update_topic: string | null
  activity_agent: string | null
  activity_next: string | null
  activity_started_at: number | null
  activity_pushed_at: number | null
  activity_last_at: number | null
}

/** The topic a Live Activity push goes to. */
function activityTopic(topic: string | null, config: ApnsConfig): string {
  return `${cleanPushTopic(topic) ?? config.topic}.push-type.liveactivity`
}

/**
 * The Live Activity tokens on the `devices` table, who is working, and the
 * pushes that start, update and end an activity on each phone.
 */
export class AgentActivity {
  readonly #db: D1Database
  readonly #now: () => number

  constructor(db: D1Database, now: () => number = Date.now) {
    this.#db = db
    this.#now = now
  }

  /** Give `deviceId` a start or update token, or with null take it away. */
  async setToken(
    deviceId: string,
    kind: ActivityTokenKind,
    target: ActivityTarget | null,
  ): Promise<void> {
    const statements = [
      this.#db
        .prepare(
          `UPDATE devices SET activity_${kind}_token = ?1, activity_${kind}_env = ?2,
             activity_${kind}_topic = ?3 WHERE id = ?4`,
        )
        .bind(target?.token ?? null, target?.env ?? null, target?.topic ?? null, deviceId),
    ]
    // One phone, one row: a token that moved to another device row takes the old row's
    // activity with it, so only the new row drives it, to its end. All at once: at no
    // moment does neither row hold the token.
    if (target !== null) {
      statements.unshift(
        this.#db
          .prepare(
            `UPDATE devices SET ${TAKE_ACTIVITY} FROM devices AS old
             WHERE devices.id = ?2 AND old.activity_${kind}_token = ?1 AND old.id <> ?2`,
          )
          .bind(target.token, deviceId),
        this.#db
          .prepare(
            `UPDATE devices SET ${CLEAR_ACTIVITY} WHERE activity_${kind}_token = ?1 AND id <> ?2`,
          )
          .bind(target.token, deviceId),
      )
    }
    await this.#db.batch(statements)
  }

  /** Forget both of `deviceId`'s tokens and whatever it was showing. */
  async forget(deviceId: string): Promise<void> {
    await this.#db
      .prepare(`UPDATE devices SET ${CLEAR_ACTIVITY} WHERE id = ?1`)
      .bind(deviceId)
      .run()
  }

  /** An agent wrote just now: every phone that can show it, or already does, takes note. */
  async record(agent: string): Promise<void> {
    await this.#db
      .prepare(
        `UPDATE devices SET activity_last_at = ?1, activity_next = ?2
         WHERE activity_start_token IS NOT NULL OR activity_agent IS NOT NULL`,
      )
      .bind(this.#now(), agent)
      .run()
  }

  /**
   * Start, update and end what is due; returns when the next push is due
   * (an update, the end, or a retry), or null when nothing is.
   */
  async wake(config: ApnsConfig, send: ActivitySend): Promise<number | null> {
    const now = this.#now()
    const { results } = await this.#db
      .prepare(
        `SELECT id, activity_start_token, activity_start_env, activity_start_topic,
           activity_update_token, activity_update_env, activity_update_topic, activity_agent,
           activity_next, activity_started_at, activity_pushed_at, activity_last_at
         FROM devices WHERE activity_next IS NOT NULL OR activity_agent IS NOT NULL`,
      )
      .all<ActivityRow>()
    if (results.length === 0) {
      return null
    }
    const jwt = await apnsJwt(config, now)
    const due = await Promise.all(
      results.map(async (row) => await this.#step(row, now, jwt, config, send)),
    )
    return due.reduce<number | null>(
      (soonest, at) => (at === null ? soonest : soonest === null ? at : Math.min(soonest, at)),
      null,
    )
  }

  /** What one phone is due: a push, then when it is next due, or null. */
  async #step(
    row: ActivityRow,
    now: number,
    jwt: string,
    config: ApnsConfig,
    send: ActivitySend,
  ): Promise<number | null> {
    const lastAt = row.activity_last_at ?? 0
    const endsAt = lastAt + ACTIVITY_QUIET_MS
    const quiet = now >= endsAt
    if (row.activity_agent === null) {
      if (row.activity_next === null) {
        return null
      }
      if (quiet || row.activity_start_token === null) {
        await this.#clearNext(row.id, row.activity_next)
        return null
      }
      return await this.#start(row, row.activity_next, now, jwt, config, send)
    }
    if (quiet) {
      return await this.#end(row, row.activity_agent, now, jwt, config, send)
    }
    if (row.activity_next === null) {
      return endsAt
    }
    const pushedAt = row.activity_pushed_at ?? 0
    const gap =
      row.activity_next === row.activity_agent ? ACTIVITY_UPDATE_EVERY_MS : ACTIVITY_TAKEOVER_MS
    if (pushedAt + gap > now) {
      return Math.min(pushedAt + gap, endsAt)
    }
    return await this.#update(row, row.activity_next, now, jwt, config, send)
  }

  async #start(
    row: ActivityRow,
    agent: string,
    now: number,
    jwt: string,
    config: ApnsConfig,
    send: ActivitySend,
  ): Promise<number | null> {
    const token = row.activity_start_token as string
    // Nothing runs on this phone, so an update token here is one from an activity that ended;
    // the new activity sends its own once it is up.
    await this.#db
      .prepare(
        `UPDATE devices SET activity_update_token = NULL, activity_update_env = NULL,
           activity_update_topic = NULL WHERE id = ?1`,
      )
      .bind(row.id)
      .run()
    const answer = await send({
      host: apnsHostFor(config, row.activity_start_env ?? 'production'),
      token,
      jwt,
      topic: activityTopic(row.activity_start_topic, config),
      priority: 10,
      body: startPayload(stateAt(agent, now, row.activity_last_at ?? now), now),
    }).catch((): ApnsAnswer => ({ status: 0, reason: null }))
    // No answer at all is not a refusal: the activity may be up, and a second start
    // would put another beside it. It counts as started.
    const unknown = answer.status === 0
    if (!unknown && isRetryable(answer)) {
      return now + PUSH_EVERY_MS
    }
    if (isDeadToken(answer)) {
      await this.#dropToken(row.id, 'start', token)
    }
    if (!unknown && (answer.status < 200 || answer.status >= 300)) {
      await this.#clearNext(row.id, agent)
      return null
    }
    // The phone may have paired again while the push was in flight: it runs on the row
    // that holds the token now.
    await this.#db
      .prepare(
        `UPDATE devices SET activity_agent = ?1, activity_started_at = ?2, activity_pushed_at = ?2,
           activity_next = CASE WHEN activity_next = ?1 THEN NULL ELSE activity_next END
         WHERE id = COALESCE((SELECT id FROM devices WHERE activity_start_token = ?4), ?3)`,
      )
      .bind(agent, now, row.id, token)
      .run()
    return (row.activity_last_at ?? now) + ACTIVITY_QUIET_MS
  }

  async #update(
    row: ActivityRow,
    agent: string,
    now: number,
    jwt: string,
    config: ApnsConfig,
    send: ActivitySend,
  ): Promise<number | null> {
    const lastAt = row.activity_last_at ?? now
    const endsAt = lastAt + ACTIVITY_QUIET_MS
    const token = row.activity_update_token
    if (token === null) {
      // The activity's own token has not come yet: keep what is due until it does.
      return Math.min(now + PUSH_EVERY_MS, endsAt)
    }
    const answer = await send({
      host: apnsHostFor(config, row.activity_update_env ?? 'production'),
      token,
      jwt,
      topic: activityTopic(row.activity_update_topic, config),
      priority: 5,
      body: updatePayload(stateAt(agent, row.activity_started_at ?? now, lastAt), now),
    }).catch((): ApnsAnswer => ({ status: 0, reason: null }))
    if (isDeadToken(answer)) {
      // The activity is gone from the phone: it is ready for the next start.
      await this.#finish(row.id, row.activity_last_at)
      return null
    }
    if (isRetryable(answer)) {
      return Math.min(now + PUSH_EVERY_MS, endsAt)
    }
    await this.#db
      .prepare(
        `UPDATE devices SET activity_agent = ?1, activity_pushed_at = ?2,
           activity_next = CASE WHEN activity_next = ?1 THEN NULL ELSE activity_next END
         WHERE id = ?3`,
      )
      .bind(agent, now, row.id)
      .run()
    return endsAt
  }

  async #end(
    row: ActivityRow,
    agent: string,
    now: number,
    jwt: string,
    config: ApnsConfig,
    send: ActivitySend,
  ): Promise<number | null> {
    const lastAt = row.activity_last_at ?? 0
    const token = row.activity_update_token
    if (token !== null && now - lastAt < ACTIVITY_GIVE_UP_MS) {
      const answer = await send({
        host: apnsHostFor(config, row.activity_update_env ?? 'production'),
        token,
        jwt,
        topic: activityTopic(row.activity_update_topic, config),
        priority: 10,
        body: endPayload(stateAt(agent, row.activity_started_at ?? lastAt, lastAt), now),
      }).catch((): ApnsAnswer => ({ status: 0, reason: null }))
      if (isRetryable(answer)) {
        return now + PUSH_EVERY_MS
      }
    }
    await this.#finish(row.id, row.activity_last_at)
    return null
  }

  /**
   * Forget what a phone shows and its update token, which died with the activity.
   * An agent write newer than `lastAt` (the one this decision was made on) landed
   * while the push was in flight: it is kept, and starts the next activity.
   */
  async #finish(deviceId: string, lastAt: number | null): Promise<void> {
    await this.#db
      .prepare(
        `UPDATE devices SET activity_agent = NULL, activity_started_at = NULL,
           activity_pushed_at = NULL, activity_update_token = NULL, activity_update_env = NULL,
           activity_update_topic = NULL,
           activity_next = CASE WHEN activity_last_at IS ?2 THEN NULL ELSE activity_next END,
           activity_last_at = CASE WHEN activity_last_at IS ?2 THEN NULL ELSE activity_last_at END
         WHERE id = ?1`,
      )
      .bind(deviceId, lastAt)
      .run()
  }

  async #clearNext(deviceId: string, agent: string): Promise<void> {
    await this.#db
      .prepare('UPDATE devices SET activity_next = NULL WHERE id = ?1 AND activity_next = ?2')
      .bind(deviceId, agent)
      .run()
  }

  /** Take away a start token APNs called dead, unless the phone has sent a new one since. */
  async #dropToken(deviceId: string, kind: ActivityTokenKind, token: string): Promise<void> {
    await this.#db
      .prepare(
        `UPDATE devices SET activity_${kind}_token = NULL, activity_${kind}_env = NULL,
           activity_${kind}_topic = NULL WHERE id = ?1 AND activity_${kind}_token = ?2`,
      )
      .bind(deviceId, token)
      .run()
  }
}
