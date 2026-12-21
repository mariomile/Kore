import { appendBlockUnderBacklinkedHeading } from '@kore/core/markdown/edit'
import { collisionStem, dailyPath, noteFileStemForTitle } from '@kore/core/graph/paths'
import { xPostDay } from '@kore/core/x/post-card'
import {
  X_DAILY_SECTION,
  X_POSTS_FOLDER,
  datedXPostTitle,
  xDailyLine,
  xPostNoteSource,
  xPostTitle,
} from '@kore/core/x/post-note'
import type { FileStore } from './files'
import type { NoteStore } from './store'
import {
  MONTHLY_READ_CAP,
  X_AUTHOR,
  XError,
  type XAccount,
  type XEnv,
  monthOf,
  readAccount,
  saveAccount,
  tokenRequest,
  xGet,
  localDay,
} from './x-account'
import { cardOf, fetchesFor } from './x-card'
import type { XPage, XTweet } from './x-tweet'

/**
 * X bookmarks into the vault (Mario, 2026-12-20/21): every post the owner
 * bookmarks on X becomes a note of the X type in `Input/X`, written by the
 * Worker so it lands with the Mac asleep.
 *
 * - `POST /x/connect` with `{ clientId, clientSecret?, timeZone }` (owner or a
 *   paired device) returns the X sign-in URL; X sends the browser back to
 *   `GET /x/callback`, which keeps the tokens and writes the type page.
 * - The cron (every 15 minutes) and `POST /x/sync` read the bookmarks: the
 *   whole list once, then only the new ones at the top. X has no bookmark
 *   webhook, so this polls. `GET /x/status` says how it went; `DELETE
 *   /x/connect` forgets the account (the notes stay).
 *
 * Money: X bills every post read ($0.001 for the app owner's own bookmarks).
 * A page is read again only until the first post already kept, folders only
 * when a new post arrived, and a monthly read cap stops a runaway loop well
 * before the owner's spending limit. A note is never touched again after it
 * is written: an unbookmark leaves it, and the user's own words under it.
 */

/**
 * Outside fetches one run may make: Workers Free allows 50 per invocation,
 * kept under it with room for the token refresh and the folder reads.
 */
const FETCH_BUDGET = 40

const PAGE_SIZE = 100
const TOP_PAGE_SIZE = 20
const FOLDER_PAGE_SIZE = 20

const TWEET_FIELDS = 'created_at,note_tweet,entities,attachments,referenced_tweets,author_id'
const EXPANSIONS =
  'author_id,attachments.media_keys,referenced_tweets.id,referenced_tweets.id.author_id'

const LEASE_KEY = 'x:run'
/** Longer than any run (a Worker invocation is cut at 30 s of wall time on a cron). */
const LEASE_MS = 5 * 60_000

/**
 * Take the run lease: true when no other run holds a live one. The callback's
 * first import, the cron and "Sync now" can fire together; one run at a time
 * keeps the account (cursor, counters) from being overwritten by a stale copy.
 */
async function takeLease(db: D1Database, now: Date): Promise<boolean> {
  const until = new Date(now.getTime() + LEASE_MS).toISOString()
  const result = await db
    .prepare(
      `INSERT INTO settings(name, value, updated_at) VALUES (?1, ?2, ?3)
       ON CONFLICT(name) DO UPDATE SET value = excluded.value, updated_at = excluded.updated_at
       WHERE settings.value < ?3`,
    )
    .bind(LEASE_KEY, until, now.toISOString())
    .run()
  return result.meta.changes > 0
}

async function dropLease(db: D1Database): Promise<void> {
  await db.prepare('DELETE FROM settings WHERE name = ?1').bind(LEASE_KEY).run()
}

/** One run's spending of outside fetches. */
class Budget {
  #left: number
  constructor(left: number) {
    this.#left = left
  }
  get left(): number {
    return this.#left
  }
  take(count = 1): boolean {
    if (this.#left < count) {
      return false
    }
    this.#left -= count
    return true
  }
}

/** The ids, of those given, the vault already holds a note for. */
async function knownIds(db: D1Database, ids: readonly string[]): Promise<Set<string>> {
  if (ids.length === 0) {
    return new Set()
  }
  const placeholders = ids.map((_, index) => `?${index + 1}`).join(', ')
  const { results } = await db
    .prepare(`SELECT id FROM x_posts WHERE id IN (${placeholders})`)
    .bind(...ids)
    .all<{ id: string }>()
  return new Set(results.map((row) => row.id))
}

async function remember(db: D1Database, id: string, path: string): Promise<void> {
  await db
    .prepare('INSERT OR IGNORE INTO x_posts(id, path, at) VALUES (?1, ?2, ?3)')
    .bind(id, path, new Date().toISOString())
    .run()
}

/**
 * A note in `Input/X` for this post written by someone else (the share sheet,
 * the copy of the dailies' posts): found by `status/<id>` in its `url:` or
 * its card, through the two full-text indexes.
 */
async function existingNote(store: NoteStore, id: string): Promise<string | null> {
  if (!/^\d+$/.test(id)) {
    return null
  }
  const status = new RegExp(String.raw`/status/${id}(?!\d)`)
  const hits = await store.containing(`status ${id}`, 10)
  return (
    hits.find((hit) => hit.path.startsWith(`${X_POSTS_FOLDER}/`) && status.test(hit.source))
      ?.path ?? null
  )
}

interface SyncContext {
  env: XEnv
  store: NoteStore
  files: FileStore | null
  account: XAccount
  budget: Budget
  /** Post id to the name of the bookmark folder it sits in. */
  folders: Map<string, string> | null
}

async function readFolders(context: SyncContext, pageSize: number): Promise<Map<string, string>> {
  const { env, account, budget } = context
  const map = new Map<string, string>()
  if (!budget.take()) {
    return map
  }
  const folders = await xGet<{ data?: { id: string; name: string }[] }>(
    env,
    account.accessToken,
    `/users/${account.userId}/bookmarks/folders`,
  )
  for (const folder of folders.data ?? []) {
    if (!budget.take()) {
      break
    }
    const posts = await xGet<{ data?: { id: string }[] }>(
      env,
      account.accessToken,
      `/users/${account.userId}/bookmarks/folders/${folder.id}`,
      new URLSearchParams({ max_results: String(pageSize) }),
    )
    for (const post of posts.data ?? []) {
      map.set(post.id, folder.name)
      account.monthReads += 1
    }
  }
  return map
}

/** Write one post's note; false when this run has no budget left for it. */
async function writePost(
  context: SyncContext,
  tweet: XTweet,
  page: XPage,
  fresh: boolean,
): Promise<boolean> {
  if (context.budget.left < fetchesFor(tweet)) {
    return false
  }
  const { store, account } = context
  const { card, url, name, handle, words, createdAt } = await cardOf(context, tweet, page)
  const day = xPostDay(createdAt)
  const captured = localDay(new Date(), account.timeZone)
  const baseTitle = xPostTitle(name, handle, words, day)
  let written: { path: string; title: string } | null = null
  for (const title of [baseTitle, ...(day === null ? [] : [datedXPostTitle(baseTitle, day)])]) {
    if ((await store.byTitle(title)) !== null) {
      continue
    }
    const source = xPostNoteSource({
      title,
      card,
      url,
      name,
      handle,
      published: createdAt === '' ? null : createdAt.slice(0, 10),
      collection: context.folders?.get(tweet.id) ?? null,
      origin: 'bookmark',
      captured,
    })
    const stem = noteFileStemForTitle(title)
    for (let ordinal = 1; ordinal <= 5 && written === null; ordinal += 1) {
      const path = `${X_POSTS_FOLDER}/${collisionStem(stem, ordinal)}.md`
      const outcome = await store.write({ path, source, baseVersion: 0, author: X_AUTHOR })
      if (outcome.status === 'ok') {
        written = { path, title }
      }
    }
    if (written !== null) {
      break
    }
  }
  if (written === null) {
    throw new XError(`No free note name for the post ${url}.`)
  }
  await remember(context.env.DB, tweet.id, written.path)
  account.imported += 1
  if (fresh) {
    account.pendingDaily.push({ date: captured, line: xDailyLine(written.title) })
  }
  return true
}

/**
 * Handle one page of bookmarks, newest first: every post the vault lacks
 * gets its note. Returns whether the page ends on a post already kept (the
 * top-of-list read stops there) and whether the run ran out of budget.
 */
async function handlePage(
  context: SyncContext,
  page: XPage,
  fresh: boolean,
): Promise<{ sawKnown: boolean; outOfBudget: boolean }> {
  const tweets = page.data ?? []
  context.account.monthReads += tweets.length
  const known = await knownIds(
    context.env.DB,
    tweets.map((tweet) => tweet.id),
  )
  const unknown = tweets.filter((tweet) => !known.has(tweet.id))
  if (unknown.length > 0 && context.folders === null) {
    context.folders = await readFolders(context, fresh ? FOLDER_PAGE_SIZE : PAGE_SIZE)
  }
  // The list is newest first: once its last post is one already kept, the
  // rest below are too.
  const last = tweets.at(-1)
  const sawKnown = last !== undefined && known.has(last.id)
  for (const tweet of unknown) {
    const elsewhere = await existingNote(context.store, tweet.id)
    if (elsewhere !== null) {
      await remember(context.env.DB, tweet.id, elsewhere)
      continue
    }
    if (!(await writePost(context, tweet, page, fresh))) {
      return { sawKnown, outOfBudget: true }
    }
  }
  return { sawKnown, outOfBudget: false }
}

function bookmarksQuery(size: number, cursor: string | null): URLSearchParams {
  const query = new URLSearchParams({
    max_results: String(size),
    'tweet.fields': TWEET_FIELDS,
    expansions: EXPANSIONS,
    'user.fields': 'name,username,profile_image_url',
    'media.fields': 'type,url,preview_image_url',
  })
  if (cursor !== null) {
    query.set('pagination_token', cursor)
  }
  return query
}

async function refreshIfDue(env: XEnv, account: XAccount, budget: Budget): Promise<void> {
  if (account.expiresAt - Date.now() > 60_000) {
    return
  }
  budget.take()
  const token = await tokenRequest(env, account.clientId, account.clientSecret, {
    grant_type: 'refresh_token',
    refresh_token: account.refreshToken,
  })
  account.accessToken = token.access_token
  account.refreshToken = token.refresh_token ?? account.refreshToken
  account.expiresAt = Date.now() + token.expires_in * 1000
  // Saved at once: X's refresh tokens work once, and a later failure must not lose the new one.
  await saveAccount(env.DB, account)
}

/** Put waiting lines into their daily notes once those exist; lines older than yesterday go. */
async function placeDailyLines(store: NoteStore, account: XAccount): Promise<void> {
  const today = localDay(new Date(), account.timeZone)
  const yesterday = localDay(new Date(Date.now() - 86_400_000), account.timeZone)
  const waiting: XAccount['pendingDaily'] = []
  const byDate = new Map<string, string[]>()
  for (const entry of account.pendingDaily) {
    if (entry.date !== today && entry.date !== yesterday) {
      continue
    }
    byDate.set(entry.date, [...(byDate.get(entry.date) ?? []), entry.line])
  }
  for (const [date, lines] of byDate) {
    const daily = (await store.byDaily(date)) ?? (await store.get(dailyPath(date)))
    if (daily === null) {
      waiting.push(...lines.map((line) => ({ date, line })))
      continue
    }
    const fresh = lines.filter((line) => !daily.source.includes(line))
    if (fresh.length === 0) {
      continue
    }
    const source = appendBlockUnderBacklinkedHeading(
      daily.source,
      X_DAILY_SECTION,
      fresh.join('\n'),
    )
    const outcome = await store.write({
      path: daily.path,
      source,
      baseVersion: daily.version,
      author: X_AUTHOR,
    })
    if (outcome.status !== 'ok') {
      waiting.push(...lines.map((line) => ({ date, line })))
    }
  }
  account.pendingDaily = waiting
}

/**
 * One run: the rest of the first full read if it is not done, else the top
 * of the list until the first post already kept. Never throws: the error is
 * kept for `/x/status` and the next run tries again.
 */
export async function syncBookmarks(
  env: XEnv,
  store: NoteStore,
  files: FileStore | null,
  now: Date = new Date(),
): Promise<void> {
  if (!(await takeLease(env.DB, now))) {
    return
  }
  try {
    await runSync(env, store, files, now)
  } finally {
    await dropLease(env.DB)
  }
}

async function runSync(
  env: XEnv,
  store: NoteStore,
  files: FileStore | null,
  now: Date,
): Promise<void> {
  const account = await readAccount(env.DB)
  if (account === null) {
    return
  }
  if (account.month !== monthOf(now)) {
    account.month = monthOf(now)
    account.monthReads = 0
  }
  const context: SyncContext = {
    env,
    store,
    files,
    account,
    budget: new Budget(FETCH_BUDGET),
    folders: null,
  }
  try {
    await refreshIfDue(env, account, context.budget)
    if (account.monthReads >= MONTHLY_READ_CAP) {
      throw new XError(
        `Stopped at ${MONTHLY_READ_CAP} posts read this month; it starts again next month.`,
      )
    }
    if (!account.backfilled) {
      await backfill(context)
    } else {
      await readTop(context)
    }
    await placeDailyLines(store, account)
    account.lastError = null
  } catch (cause) {
    account.lastError = cause instanceof Error ? cause.message : String(cause)
    console.warn('X bookmarks:', account.lastError)
  } finally {
    account.lastRunAt = now.toISOString()
    await saveAccount(env.DB, account)
  }
}

async function backfill(context: SyncContext): Promise<void> {
  const { env, account, budget } = context
  while (budget.take() && account.monthReads < MONTHLY_READ_CAP) {
    const page = await xGet<XPage>(
      env,
      account.accessToken,
      `/users/${account.userId}/bookmarks`,
      bookmarksQuery(PAGE_SIZE, account.cursor),
    )
    const { outOfBudget } = await handlePage(context, page, false)
    if (outOfBudget) {
      return
    }
    const next = page.meta?.next_token ?? null
    account.cursor = next
    if (next === null) {
      account.backfilled = true
      return
    }
  }
}

async function readTop(context: SyncContext): Promise<void> {
  const { env, account, budget } = context
  let cursor: string | null = null
  // A few pages at most: someone who bookmarked more than that in 15 minutes
  // gets the rest on the next runs.
  for (let pages = 0; pages < 3 && budget.take(); pages += 1) {
    const page: XPage = await xGet<XPage>(
      env,
      account.accessToken,
      `/users/${account.userId}/bookmarks`,
      bookmarksQuery(TOP_PAGE_SIZE, cursor),
    )
    const { sawKnown, outOfBudget } = await handlePage(context, page, true)
    cursor = page.meta?.next_token ?? null
    if (sawKnown || outOfBudget || cursor === null) {
      return
    }
  }
}
