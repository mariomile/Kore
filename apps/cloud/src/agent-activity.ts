/**
 * An agent at work, on the iPhone's Dynamic Island with the app closed
 * (Worker 0.29.0). While an outside agent (Claude, ChatGPT) writes over MCP,
 * each phone that handed over a Live Activity start token gets one push that
 * starts an activity; the pushes that follow keep it current and end it.
 *
 * - **Start**: an agent's write starts an activity on every phone with a
 *   start token and none running. One per sitting: it runs until the agent
 *   has been quiet for {@link ACTIVITY_QUIET_MS}.
 * - **Update**: another agent taking over, or {@link ACTIVITY_UPDATE_EVERY_MS}
 *   since the last push while the agent keeps writing, goes to the update
 *   token the activity sent. Low priority: it does not spend Apple's budget.
 *   An activity the person swiped away stays away until the sitting is over.
 * - **End**: {@link ACTIVITY_QUIET_MS} with no agent write ends it, and the
 *   phone is ready for the next start.
 * - **Who wrote last, and when** is one fact for the whole vault: the live
 *   Durable Object keeps it (`live.ts`). A phone's row says only what that
 *   phone shows and when it was last pushed.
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

/** The newest write an agent made, whichever phone hears of it. */
export interface AgentWrite {
  agent: string
  /** Unix milliseconds. */
  at: number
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
  /** Unix seconds after which Apple gives up on a phone it cannot reach. */
  expiration?: number
  body: ActivityPayload
}

/** Sends one Live Activity push; the Worker's own uses `fetch` (tests pass a fake APNs). */
export type ActivitySend = (push: ActivityPush) => Promise<ApnsAnswer>

export const activityWithFetch: ActivitySend = async (push) =>
  await postToApns({ ...push, pushType: 'liveactivity' })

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

/** What a device row shows, emptied: no activity runs on that phone. */
const CLEAR_SHOWN = `activity_update_token = NULL, activity_agent = NULL,
  activity_started_at = NULL, activity_pushed_at = NULL`

/**
 * What the row `old` was showing, with the token that reaches it: only that of a running
 * activity (one left over reaches nothing), and never over one the phone has already
 * given the new row.
 */
const TAKE_ACTIVITY = `activity_update_token = CASE
    WHEN devices.activity_update_token IS NULL AND old.activity_agent IS NOT NULL
    THEN old.activity_update_token ELSE devices.activity_update_token END,
  activity_agent = old.activity_agent, activity_started_at = old.activity_started_at,
  activity_pushed_at = old.activity_pushed_at`

interface ActivityRow {
  id: string
  /** Where the phone's pushes go, silent ones too (`push.ts`). */
  push_env: PushEnv | null
  push_topic: string | null
  activity_start_token: string | null
  activity_update_token: string | null
  /** The agent the phone shows; null when no activity runs on it. */
  activity_agent: string | null
  activity_started_at: number | null
  /** The last push that is not to be repeated: a write after it is news to the phone. */
  activity_pushed_at: number | null
}

/** Sends one push to a phone; no answer at all is status 0. */
type Deliver = (
  row: ActivityRow,
  push: Pick<ActivityPush, 'token' | 'priority' | 'expiration' | 'body'>,
) => Promise<ApnsAnswer>

/**
 * The Live Activity tokens on the `devices` table, what each phone shows, and
 * the pushes that start, update and end an activity on it.
 */
export class AgentActivity {
  readonly #db: D1Database
  readonly #now: () => number

  constructor(db: D1Database, now: () => number = Date.now) {
    this.#db = db
    this.#now = now
  }

  /** Give `deviceId` a start or update token. */
  async setToken(deviceId: string, kind: ActivityTokenKind, target: ActivityTarget): Promise<void> {
    // One phone, one row: a token that moved to another device row takes the old row's
    // activity with it, so only the new row drives it, to its end. All at once: at no
    // moment does neither row hold the token.
    await this.#db.batch([
      this.#db
        .prepare(
          `UPDATE devices SET ${TAKE_ACTIVITY} FROM devices AS old
           WHERE devices.id = ?2 AND old.activity_${kind}_token = ?1 AND old.id <> ?2`,
        )
        .bind(target.token, deviceId),
      this.#db
        .prepare(
          `UPDATE devices SET activity_start_token = NULL, ${CLEAR_SHOWN}
           WHERE activity_${kind}_token = ?1 AND id <> ?2`,
        )
        .bind(target.token, deviceId),
      this.#db
        .prepare(
          `UPDATE devices SET activity_${kind}_token = ?1, push_env = ?2, push_topic = ?3
           WHERE id = ?4`,
        )
        .bind(target.token, target.env, target.topic, deviceId),
    ])
  }

  /** Forget both of `deviceId`'s tokens and whatever it was showing. */
  async forget(deviceId: string): Promise<void> {
    await this.#db
      .prepare(`UPDATE devices SET activity_start_token = NULL, ${CLEAR_SHOWN} WHERE id = ?1`)
      .bind(deviceId)
      .run()
  }

  /**
   * Start, update and end what is due after `write`, the newest an agent made;
   * returns when the next push is due (an update, the end, or a retry), or null
   * when nothing is.
   */
  async wake(config: ApnsConfig, send: ActivitySend, write: AgentWrite): Promise<number | null> {
    const now = this.#now()
    const quiet = now >= write.at + ACTIVITY_QUIET_MS
    const { results } = await this.#db
      .prepare(
        `SELECT id, push_env, push_topic, activity_start_token, activity_update_token,
           activity_agent, activity_started_at, activity_pushed_at
         FROM devices WHERE activity_agent IS NOT NULL OR activity_start_token IS NOT NULL`,
      )
      .all<ActivityRow>()
    const rows = results.filter(
      (row) => row.activity_agent !== null || (!quiet && write.at > (row.activity_pushed_at ?? 0)),
    )
    if (rows.length === 0) {
      return null
    }
    const jwt = await apnsJwt(config, now)
    const deliver: Deliver = async (row, push) =>
      await send({
        ...push,
        host: apnsHostFor(config, row.push_env ?? 'production'),
        jwt,
        topic: `${row.push_topic ?? config.topic}.push-type.liveactivity`,
      }).catch((): ApnsAnswer => ({ status: 0, reason: null }))
    const due = await Promise.all(
      rows.map(async (row) => {
        if (row.activity_agent === null) {
          return await this.#start(row, write, now, deliver)
        }
        return quiet
          ? await this.#end(row, row.activity_agent, write, now, deliver)
          : await this.#update(row, write, now, deliver)
      }),
    )
    return due.reduce<number | null>(
      (soonest, at) => (at === null ? soonest : soonest === null ? at : Math.min(soonest, at)),
      null,
    )
  }

  async #start(
    row: ActivityRow,
    { agent, at }: AgentWrite,
    now: number,
    deliver: Deliver,
  ): Promise<number | null> {
    const token = row.activity_start_token as string
    const endsAt = at + ACTIVITY_QUIET_MS
    // Marked as up before the push goes: a phone that pairs again meanwhile takes the
    // activity with it, and an answer that never comes starts no second one. An update
    // token here is one from an activity that ended; the new one sends its own.
    await this.#db
      .prepare(
        `UPDATE devices SET activity_update_token = NULL, activity_agent = ?2,
           activity_started_at = ?3, activity_pushed_at = ?3 WHERE activity_start_token = ?1`,
      )
      .bind(token, agent, now)
      .run()
    const answer = await deliver(row, {
      token,
      priority: 10,
      // A phone back online after the sitting hears nothing of it.
      expiration: seconds(endsAt),
      body: startPayload(stateAt(agent, now, at), now),
    })
    if (answer.status === 0 || (answer.status >= 200 && answer.status < 300)) {
      return endsAt
    }
    // Refused: nothing is up. The same write starts it again only if Apple may still take it.
    const retry = isRetryable(answer)
    await this.#db
      .prepare(
        `UPDATE devices SET activity_start_token = ?2, activity_agent = NULL,
           activity_started_at = NULL, activity_pushed_at = ?3 WHERE activity_start_token = ?1`,
      )
      .bind(token, isDeadToken(answer) ? null : token, retry ? null : now)
      .run()
    return retry ? now + PUSH_EVERY_MS : null
  }

  async #update(
    row: ActivityRow,
    { agent, at }: AgentWrite,
    now: number,
    deliver: Deliver,
  ): Promise<number> {
    const endsAt = at + ACTIVITY_QUIET_MS
    const pushedAt = row.activity_pushed_at ?? 0
    const takeover = agent !== row.activity_agent
    if (!takeover && at <= pushedAt) {
      return endsAt
    }
    const dueAt = pushedAt + (takeover ? ACTIVITY_TAKEOVER_MS : ACTIVITY_UPDATE_EVERY_MS)
    if (dueAt > now) {
      return Math.min(dueAt, endsAt)
    }
    const token = row.activity_update_token
    if (token === null) {
      // The activity's own token has not come yet, or died with it: look again.
      return Math.min(now + PUSH_EVERY_MS, endsAt)
    }
    const answer = await deliver(row, {
      token,
      priority: 5,
      body: updatePayload(stateAt(agent, row.activity_started_at ?? now, at), now),
    })
    if (isRetryable(answer)) {
      return Math.min(now + PUSH_EVERY_MS, endsAt)
    }
    // A dead token is an activity the person swiped away: only the token goes, so the row
    // still counts as showing and nothing starts again in this sitting.
    await this.#db
      .prepare(
        `UPDATE devices SET activity_update_token = ?2, activity_agent = ?3,
           activity_pushed_at = ?4 WHERE activity_update_token = ?1`,
      )
      .bind(token, isDeadToken(answer) ? null : token, agent, now)
      .run()
    return endsAt
  }

  async #end(
    row: ActivityRow,
    agent: string,
    { at }: AgentWrite,
    now: number,
    deliver: Deliver,
  ): Promise<number | null> {
    const token = row.activity_update_token
    if (token !== null && now - at < ACTIVITY_GIVE_UP_MS) {
      const answer = await deliver(row, {
        token,
        priority: 10,
        body: endPayload(stateAt(agent, row.activity_started_at ?? at, at), now),
      })
      if (isRetryable(answer)) {
        return now + PUSH_EVERY_MS
      }
    }
    // By its token too: the phone may have paired again while the push was in flight.
    await this.#db
      .prepare(`UPDATE devices SET ${CLEAR_SHOWN} WHERE id = ?1 OR activity_update_token = ?2`)
      .bind(row.id, token)
      .run()
    return null
  }
}
