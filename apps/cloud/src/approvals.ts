import { z } from 'zod'
import { hashSecret, randomSecret } from './secrets'

/**
 * Approving an agent inside Kore. The page an agent opens (`consent-page.ts`)
 * shows a number and a link into the app; the app, holding the owner's or a
 * paired device's key, asks here who wants in and offers three numbers.
 * Picking the one on the page is the approval: whoever has only the link, as
 * when someone else sent it, can't tell which, and a wrong pick ends it. The browser that
 * opened the page then finishes the sign-in (`consent.ts`), so the app never
 * sees the agent's OAuth code.
 *
 * A request lives as long as the OAuth library's consent handle, which is
 * stored here only as a hash.
 */

/** The OAuth library's own limit on a consent page. */
export const APPROVAL_MINUTES = 10

const CHOICES = 3

/** What a connected agent may do with the vault. */
export const agentAccess = z.enum(['read', 'write'])
export type AgentAccess = z.infer<typeof agentAccess>

/** The app's answer to a request. */
const answer = z.discriminatedUnion('decision', [
  z.object({ decision: z.literal('allow'), number: z.number(), access: agentAccess }),
  z.object({ decision: z.literal('deny') }),
])

/** What the browser's page learns while it waits. */
export type ApprovalStatus = 'pending' | 'approved' | 'denied' | 'expired'

/** A request as the app sees it: `numbers` holds the right one, unmarked. */
export interface ApprovalRequest {
  id: string
  name: string
  host: string
  numbers: number[]
  expiresAt: string
}

/** A number to show, and the choices that hide it: distinct, and sorted so their order tells nothing. */
function drawNumbers(): { number: number; numbers: number[] } {
  const draw = () => 10 + ((crypto.getRandomValues(new Uint32Array(1))[0] ?? 0) % 90)
  const number = draw()
  const numbers = new Set([number])
  while (numbers.size < CHOICES) {
    numbers.add(draw())
  }
  return { number, numbers: [...numbers].toSorted((left, right) => left - right) }
}

export class ApprovalRegistry {
  readonly #db: D1Database
  readonly #now: () => Date

  constructor(db: D1Database, now: () => Date = () => new Date()) {
    this.#db = db
    this.#now = now
  }

  /** Records the request behind a consent page; expired ones are swept. */
  async open(
    handle: string,
    agent: { name: string; host: string },
  ): Promise<{ id: string; number: number }> {
    const id = randomSecret(16)
    const { number, numbers } = drawNumbers()
    const now = this.#now()
    await this.#db.batch([
      this.#db.prepare('DELETE FROM approvals WHERE expires_at <= ?1').bind(now.toISOString()),
      this.#db
        .prepare(
          `INSERT INTO approvals(id, handle_hash, name, host, number, numbers, expires_at)
           VALUES (?1, ?2, ?3, ?4, ?5, ?6, ?7)`,
        )
        .bind(
          id,
          await hashSecret(handle),
          agent.name,
          agent.host,
          number,
          JSON.stringify(numbers),
          new Date(now.getTime() + APPROVAL_MINUTES * 60_000).toISOString(),
        ),
    ])
    return { id, number }
  }

  /** The request waiting under `id`; null once it is answered or expired. */
  async waiting(id: string): Promise<ApprovalRequest | null> {
    const row = await this.#db
      .prepare(
        `SELECT name, host, numbers, expires_at FROM approvals
         WHERE id = ?1 AND status = 'pending' AND expires_at > ?2`,
      )
      .bind(id, this.#now().toISOString())
      .first<{ name: string; host: string; numbers: string; expires_at: string }>()
    return row === null
      ? null
      : {
          id,
          name: row.name,
          host: row.host,
          numbers: z.array(z.number()).parse(JSON.parse(row.numbers)),
          expiresAt: row.expires_at,
        }
  }

  /**
   * Answers a waiting request, once: the right number allows it, any other
   * one ends it. Null when nothing waits under `id`.
   */
  async allow(id: string, number: number, access: AgentAccess): Promise<ApprovalStatus | null> {
    const row = await this.#db
      .prepare(
        `UPDATE approvals SET access = ?3,
           status = CASE WHEN number = ?2 THEN 'approved' ELSE 'denied' END
         WHERE id = ?1 AND status = 'pending' AND expires_at > ?4 RETURNING status`,
      )
      .bind(id, number, access, this.#now().toISOString())
      .first<{ status: ApprovalStatus }>()
    return row?.status ?? null
  }

  /** Turns a waiting request down; false when nothing waits under `id`. */
  async deny(id: string): Promise<boolean> {
    const result = await this.#db
      .prepare(
        `UPDATE approvals SET status = 'denied'
         WHERE id = ?1 AND status = 'pending' AND expires_at > ?2`,
      )
      .bind(id, this.#now().toISOString())
      .run()
    return result.meta.changes > 0
  }

  /** Where the request behind a page's `handle` stands. */
  async status(handle: string): Promise<ApprovalStatus> {
    const row = await this.#db
      .prepare('SELECT status FROM approvals WHERE handle_hash = ?1 AND expires_at > ?2')
      .bind(await hashSecret(handle), this.#now().toISOString())
      .first<{ status: ApprovalStatus }>()
    return row?.status ?? 'expired'
  }

  /**
   * Closes the request behind a page's `handle`: whatever the page ends in,
   * the app can no longer answer it. Returns the agent as the page and the app
   * named it, with the access Kore allowed (null when it had not said yes);
   * null when there was no request.
   */
  async close(handle: string): Promise<{ agent: string; access: AgentAccess | null } | null> {
    const row = await this.#db
      .prepare('DELETE FROM approvals WHERE handle_hash = ?1 RETURNING name, status, access')
      .bind(await hashSecret(handle))
      .first<{ name: string; status: ApprovalStatus; access: AgentAccess | null }>()
    return row === null
      ? null
      : { agent: row.name, access: row.status === 'approved' ? row.access : null }
  }
}

/**
 * `/approvals/<id>`, for the app (the Worker checks its key first): `GET`
 * says who asks and the numbers to offer; `POST` answers with `{ decision:
 * 'allow', number, access }` or `{ decision: 'deny' }`. 410 once the request
 * is answered or expired, 409 for a wrong number, which also ends it.
 */
export async function handleApprovals(request: Request, db: D1Database): Promise<Response> {
  const id = new URL(request.url).pathname.slice('/approvals/'.length)
  const approvals = new ApprovalRegistry(db)
  const ended = () => Response.json({ error: 'this request has ended' }, { status: 410 })
  if (request.method === 'GET') {
    const waiting = await approvals.waiting(id)
    return waiting === null ? ended() : Response.json(waiting)
  }
  if (request.method !== 'POST') {
    return new Response(null, { status: 405, headers: { allow: 'GET, POST' } })
  }
  const { data } = answer.safeParse(await request.json().catch(() => null))
  if (data === undefined) {
    return Response.json(
      { error: "expected { decision: 'allow', number, access } or { decision: 'deny' }" },
      { status: 400 },
    )
  }
  if (data.decision === 'deny') {
    return (await approvals.deny(id)) ? new Response(null, { status: 204 }) : ended()
  }
  const status = await approvals.allow(id, data.number, data.access)
  if (status === null) {
    return ended()
  }
  return status === 'approved'
    ? new Response(null, { status: 204 })
    : Response.json({ error: 'that is not the number on the page' }, { status: 409 })
}
