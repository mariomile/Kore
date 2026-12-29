import { pairRenames } from '@kore/core/cloud/same-note'
import { isMassDeletion, pairMoves } from '@kore/core/sync/mass-deletion'
import { z } from 'zod'
import type { ActivityCursor } from './activity'
import { cleanAuthor, cleanWhy } from './caller'
import { MAX_SOURCE_BYTES, byteLength, isNotePath, isPrivateSource } from './note'
import { onePerNote } from './spelling'
import type { DeletionPressure } from './cache'
import type { Change, NoteStore, WriteRequest } from './store'

/**
 * The Kore app's two-way sync over plain HTTP, authenticated with the vault's
 * owner key (never an agent's OAuth token):
 *
 * - `GET /sync/changes?since=<seq>&limit=<n>`: every write after `since`,
 *   oldest first, deletions as `source: null`. The client stores the last
 *   `seq` it applied and asks again while `more` is true.
 * - `POST /sync/push` with `{ writes: [{ path, source | null, baseVersion, meta?, author?, purge? }] }`:
 *   compare-and-swap writes. `meta` is the note's title, tags and text as the
 *   app's own parser read them, which spares the Worker's CPU budget. Each comes back `ok` with its new version, or
 *   `conflict` with the note as it is now so the client keeps both sides,
 *   or `rejected` with the reason (bad path, private, too large).
 *   Deletions that would make a mass deletion (the same rule as git sync,
 *   counted over the last hour so a wipe split across pushes is caught too)
 *   come back `rejected` and the response carries `paused`; the client asks
 *   the user and pushes again with `confirmDeletions: true`. A deletion with
 *   `purge: true` (the note became private) also forgets its kept versions,
 *   and is never held: the note is still on the device.
 *   A note deleted and created elsewhere in one push is a move when the text
 *   is the same or nearly (`same-note.ts` in the core).
 *   A write with `why` (a restore) always keeps the text it replaces. `author`
 *   names the agent that made the write on the device; without one it is the
 *   owner's.
 * - `GET /sync/history?path=<p>&limit=<n>`: a note's kept versions, newest first.
 *   With `source=1` each carries its text, and `live` says who wrote the
 *   note's current text and when (null once it is deleted).
 * - `GET /sync/version?id=<id>`: one kept version with its text.
 * - `GET /sync/activity?by=agents|owner&limit=<n>&after=<cursor>`: writes across
 *   all notes, newest first and without their texts. `next` is the cursor of
 *   the page after, null at the end.
 * - `GET /sync/activity/texts?path=<p>&version=<n>`: a note's text `before` and
 *   `after` the write that made that version, null where there was no note.
 * - `GET /sync/trash?limit=<n>`: deleted notes still kept, newest first. A
 *   note is restored by pushing its kept text with the tombstone's version.
 */

/**
 * Most writes one push may carry. Bounded by D1's per-invocation query cap:
 * a push is one batch of `1 + writes` statements plus one conflict read.
 */
export const MAX_PUSH_WRITES = 20

/**
 * Most writes in one push that arrive without `meta`, which the Worker must
 * parse itself. Parsing a typical note costs about 1 ms of CPU (median of a
 * 5,165-note vault, p95 2.7 ms) and Workers Free allows 10 ms per request.
 */
export const MAX_UNPARSED_PUSH_WRITES = 5

/** Deletions within this window count together against the mass-deletion guard. */
export const DELETION_WINDOW_MS = 60 * 60 * 1000

/** Why the guard holds a deletion back, as the client matches it. */
export const MASS_DELETION_REASON = 'massDeletion'

const DEFAULT_CHANGES = 200
const MAX_CHANGES = 500
/**
 * Note text one page of changes may carry. Notes go up to 1 MB each, and a
 * full page of big ones would outgrow the Worker's 128 MB; the first note of
 * a page always comes, whatever its size.
 */
export const PAGE_BYTES = 8 * 1024 * 1024

function json(body: unknown, status = 200): Response {
  return new Response(JSON.stringify(body), {
    status,
    headers: { 'content-type': 'application/json' },
  })
}

function badRequest(message: string): Response {
  return json({ error: message }, 400)
}

function nonNegativeInteger(value: string | null, fallback: number): number | null {
  if (value === null || value === '') {
    return fallback
  }
  return /^\d+$/.test(value) ? Number(value) : null
}

/** A page read from a feed; `trimmed` when it stopped short of `limit` with more to come. */
export interface FeedRead<Change> {
  changes: Change[]
  trimmed?: boolean
}

/**
 * One page of a change feed (notes or files) after `?since=`, at most
 * `?limit=` long: what a client pulls, with the cursor to ask from next.
 */
export async function feedPage<Change extends { seq: number }>(
  url: URL,
  read: (since: number, limit: number) => Promise<FeedRead<Change>>,
): Promise<Response> {
  const since = nonNegativeInteger(url.searchParams.get('since'), 0)
  const limit = nonNegativeInteger(url.searchParams.get('limit'), DEFAULT_CHANGES)
  if (since === null || limit === null || limit === 0) {
    return badRequest('`since` and `limit` must be non-negative integers (limit at least 1)')
  }
  const capped = Math.min(limit, MAX_CHANGES)
  const { changes: page, trimmed = false } = await read(since, capped)
  return json({
    changes: page,
    cursor: page.at(-1)?.seq ?? since,
    more: trimmed || page.length === capped,
  })
}

/** Why a write may not enter the store, or null when it may. */
export function rejectWrite(write: WriteRequest): string | null {
  if (!isNotePath(write.path)) {
    return 'not a vault-relative .md path outside hidden folders'
  }
  if (write.source !== null) {
    if (isPrivateSource(write.source)) {
      return 'private notes never enter Kore Cloud'
    }
    if (byteLength(write.source) > MAX_SOURCE_BYTES) {
      return 'larger than Kore Cloud stores (1 MB)'
    }
  }
  return null
}

/** Longest title or index text a push may carry for one note. */
const MAX_META_CHARS = MAX_SOURCE_BYTES

const metaSchema = z.object({
  title: z.string().max(MAX_META_CHARS),
  tags: z.array(z.string().max(200)).max(500),
  text: z.string().max(MAX_META_CHARS),
})

const writeSchema = z.object({
  path: z.string().max(1024),
  source: z.string().nullable(),
  baseVersion: z.number().int().nonnegative().max(Number.MAX_SAFE_INTEGER),
  meta: metaSchema.nullish(),
  /** With a deletion: the note became private, so its history leaves too. */
  purge: z.boolean().optional(),
  /** Why this write was made (a restore, an agent's reason): the history keeps the text it replaces. */
  why: z.string().max(MAX_META_CHARS).optional(),
  /** The agent that made this write on the device; absent or blank for the owner. */
  author: z.string().max(MAX_META_CHARS).optional(),
})

const pushSchema = z.object({
  writes: z.array(writeSchema).max(MAX_PUSH_WRITES),
  confirmDeletions: z.boolean().optional(),
})

interface ParsedPush {
  writes: WriteRequest[]
  confirmDeletions: boolean
}

function parsePush(body: unknown, device: string | null): ParsedPush | string {
  const parsed = pushSchema.safeParse(body)
  if (!parsed.success) {
    return z.prettifyError(parsed.error)
  }
  const seen = new Set<string>()
  let unparsed = 0
  const writes: WriteRequest[] = []
  for (const { path, source, baseVersion, meta, purge, why, author } of parsed.data.writes) {
    if (seen.has(path)) {
      return `${path} appears twice in one push`
    }
    seen.add(path)
    if (source !== null && (meta === undefined || meta === null)) {
      unparsed += 1
    }
    writes.push({
      path,
      source,
      baseVersion,
      meta: meta ?? undefined,
      device,
      author: cleanAuthor(author),
      why: cleanWhy(why),
      purge: source === null && purge === true,
    })
  }
  if (unparsed > MAX_UNPARSED_PUSH_WRITES) {
    return `at most ${MAX_UNPARSED_PUSH_WRITES} writes without meta per push`
  }
  return { writes, confirmDeletions: parsed.data.confirmDeletions === true }
}

/** A push's answer: one result per write, in order, and `paused` when deletions wait. */
export interface PushResponse<Outcome> {
  paused?: { deleted: number; tracked: number }
  results: (({ path: string } & Outcome) | { path: string; status: 'rejected'; reason: string })[]
}

/**
 * The shape every push shares (notes and files): writes refused up front
 * keep their reason; deletions that would make a mass deletion (counted
 * with those of the last hour) are held for the user's yes, and once one is
 * held every later deletion is held too until the user confirms (see
 * `HOLD_MS`); the rest are applied together, and the results come back in
 * the request's order.
 */
export async function applyPush<
  Write extends { path: string; movedTo?: string | undefined },
  Outcome,
>(options: {
  writes: readonly Write[]
  /** Why each write is refused, or null when it may go in. */
  rejections: readonly (string | null)[]
  isDeletion: (write: Write) => boolean
  /** A path new to Kore Cloud: with a deletion of the same name, a move. */
  isCreation: (write: Write) => boolean
  /**
   * The moves as their contents tell them, deleted path → created path: only
   * these are recorded. Absent: a file name is enough.
   */
  renames?: (deletions: Write[], creations: Write[]) => Promise<ReadonlyMap<string, string>>
  confirmDeletions: boolean
  pressure: () => Promise<DeletionPressure>
  /** Start or extend the hold (true), or lift it after the user's yes (false). */
  hold: (held: boolean) => Promise<void>
  apply: (accepted: Write[]) => Promise<Outcome[]>
}): Promise<PushResponse<Outcome>> {
  const reasons = [...options.rejections]
  const accepted = (index: number): boolean => reasons[index] === null
  // A move (a folder renamed) deletes a path and creates another: it takes
  // nothing away, so it is never held and never counts toward a wipe.
  const deleted = options.writes.filter(
    (write, index) => accepted(index) && options.isDeletion(write),
  )
  const created = options.writes.filter(
    (write, index) => accepted(index) && options.isCreation(write),
  )
  const isMixed = deleted.length > 0 && created.length > 0
  const renames = isMixed ? await options.renames?.(deleted, created) : undefined
  const moves = pairMoves(
    deleted.map((write) => write.path),
    created.map((write) => write.path),
    renames,
  )
  const recorded = renames ?? moves
  const writes = options.writes.map((write) => {
    const movedTo = options.isDeletion(write) ? recorded.get(write.path) : undefined
    return movedTo === undefined ? write : { ...write, movedTo }
  })
  const isLoss = (write: Write, index: number): boolean =>
    accepted(index) && options.isDeletion(write) && !moves.has(write.path)
  let paused: { deleted: number; tracked: number } | null = null
  const deletions = writes.filter(isLoss).length
  if (!options.confirmDeletions && deletions > 0) {
    const { live, recentlyDeleted, held } = await options.pressure()
    const total = recentlyDeleted + deletions
    if (held || isMassDeletion(total)) {
      paused = { deleted: total, tracked: live + recentlyDeleted }
      for (const [index, write] of writes.entries()) {
        if (isLoss(write, index)) {
          reasons[index] = MASS_DELETION_REASON
        }
      }
    }
  }
  const outcomes = await options.apply(writes.filter((_, index) => accepted(index)))
  if (paused !== null) {
    await options.hold(true)
  } else if (options.confirmDeletions && deletions > 0) {
    await options.hold(false)
  }
  let next = 0
  return {
    ...(paused === null ? {} : { paused }),
    results: writes.map((write, index) => {
      const reason = reasons[index]
      if (reason !== null && reason !== undefined) {
        return { path: write.path, status: 'rejected', reason }
      }
      const outcome = outcomes[next] as Outcome
      next += 1
      return { path: write.path, ...outcome }
    }),
  }
}

/** `answer` with each result under its path as the device `sent` it (`spelling.ts`). */
export function asSent<Outcome>(
  answer: PushResponse<Outcome>,
  sent: readonly { path: string }[],
): PushResponse<Outcome> {
  const results = answer.results.map((result, index) => ({
    ...result,
    path: sent[index]?.path ?? result.path,
  }))
  return { ...answer, results }
}

async function push(request: Request, store: NoteStore, device: string | null): Promise<Response> {
  let body: unknown
  try {
    body = await request.json()
  } catch {
    return badRequest('body is not JSON')
  }
  const parsed = parsePush(body, device)
  if (typeof parsed === 'string') {
    return badRequest(parsed)
  }
  const writes = await onePerNote(parsed.writes, (paths) => store.stored(paths))
  const answer = await applyPush({
    writes,
    rejections: writes.map(rejectWrite),
    isDeletion: (write) => write.source === null && write.purge !== true,
    isCreation: (write) => write.source !== null && write.baseVersion === 0,
    renames: async (deletions, creations) => {
      const sources = await store.links.sources(deletions.map(({ path }) => path))
      return pairRenames(
        [...sources].map(([path, source]) => ({ path, source })),
        creations.map(({ path, source }) => ({ path, source: source ?? '' })),
      )
    },
    confirmDeletions: parsed.confirmDeletions,
    pressure: () => store.deletionPressure(DELETION_WINDOW_MS),
    hold: (held) => store.holdDeletions(held),
    apply: (accepted) => store.writeMany(accepted),
  })
  return json(asSent(answer, parsed.writes))
}

const DEFAULT_VERSIONS = 50
const MAX_VERSIONS = 200

function listLimit(url: URL): number | null {
  const limit = nonNegativeInteger(url.searchParams.get('limit'), DEFAULT_VERSIONS)
  return limit === null || limit === 0 ? null : Math.min(limit, MAX_VERSIONS)
}

async function history(url: URL, store: NoteStore): Promise<Response> {
  const path = url.searchParams.get('path')
  const limit = listLimit(url)
  if (path === null || !isNotePath(path) || limit === null) {
    return badRequest('`path` must be a note path and `limit` at least 1')
  }
  if (url.searchParams.get('source') !== '1') {
    return json({ versions: await store.history.of(path, limit) })
  }
  const [live, versions] = await Promise.all([
    store.history.live(path),
    store.history.of(path, limit, true),
  ])
  return json({ live, versions })
}

async function version(url: URL, store: NoteStore): Promise<Response> {
  const id = nonNegativeInteger(url.searchParams.get('id'), 0)
  if (id === null || id === 0) {
    return badRequest('`id` must be a positive integer')
  }
  const found = await store.history.version(id)
  return found === null ? json({ error: 'not found' }, 404) : json(found)
}

/** A page's cursor, `<at> <path>`; null when it is not one. */
function activityCursor(value: string): ActivityCursor | null {
  const space = value.indexOf(' ')
  return space <= 0 ? null : { at: value.slice(0, space), path: value.slice(space + 1) }
}

async function activity(url: URL, store: NoteStore): Promise<Response> {
  const writer = url.searchParams.get('by') ?? 'agents'
  const after = url.searchParams.get('after')
  const cursor = after === null ? undefined : activityCursor(after)
  const limit = listLimit(url)
  if ((writer !== 'agents' && writer !== 'owner') || cursor === null || limit === null) {
    return badRequest('`by` is agents or owner, `after` a cursor, `limit` at least 1')
  }
  const entries = await store.activity.page(writer, limit, cursor)
  const last = entries.length === limit ? entries.at(-1) : undefined
  return json({ entries, next: last === undefined ? null : `${last.at} ${last.path}` })
}

async function activityTexts(url: URL, store: NoteStore): Promise<Response> {
  const path = url.searchParams.get('path')
  const made = nonNegativeInteger(url.searchParams.get('version'), 0)
  if (path === null || !isNotePath(path) || made === null || made === 0) {
    return badRequest('`path` must be a note path and `version` a positive integer')
  }
  const texts = await store.activity.texts(path, made)
  return texts === null ? json({ error: 'not found' }, 404) : json(texts)
}

async function trash(url: URL, store: NoteStore): Promise<Response> {
  const limit = listLimit(url)
  if (limit === null) {
    return badRequest('`limit` must be at least 1')
  }
  return json({ notes: await store.history.trash(limit) })
}

/**
 * Handle `/sync/*` (already authenticated with the owner key or a device
 * key). `device` names the device making the writes, for the history;
 * `onPulled` hears of the changes a device took.
 */
export async function handleSync(
  request: Request,
  store: NoteStore,
  device: string | null = null,
  onPulled: (changes: readonly Change[]) => void = () => {},
): Promise<Response> {
  const url = new URL(request.url)
  if (request.method === 'GET') {
    switch (url.pathname) {
      case '/sync/changes':
        return await feedPage(url, async (since, limit) => {
          const read = await store.changes(since, limit, PAGE_BYTES)
          onPulled(read.changes)
          return read
        })
      case '/sync/history':
        return await history(url, store)
      case '/sync/version':
        return await version(url, store)
      case '/sync/activity':
        return await activity(url, store)
      case '/sync/activity/texts':
        return await activityTexts(url, store)
      case '/sync/trash':
        return await trash(url, store)
    }
  }
  if (url.pathname === '/sync/push' && request.method === 'POST') {
    return await push(request, store, device)
  }
  return json({ error: 'not found' }, 404)
}
