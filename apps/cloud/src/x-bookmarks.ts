import { appendBlockUnderBacklinkedHeading } from '@kore/core/markdown/edit'
import { renderNotePlacement } from '@kore/core/connectors/pattern'
import { collisionStem, dailyPath, noteFileStemForTitle } from '@kore/core/graph/paths'
import { xPostDay } from '@kore/core/x/post-card'
import {
  X_POSTS_FOLDER,
  xDailyLine,
  xPostNoteSource,
  xPostTitle,
  xPostTitles,
} from '@kore/core/x/post-note'
import { noteTags, readConnectorSettings, type ConnectorSettings } from './connector-settings'
import { runApply } from './connector-apply'
import type { FileStore } from './files'
import { dropLease, takeLease } from './settings-row'
import type { NoteStore } from './store'
import {
  MONTHLY_READ_CAP,
  X_AUTHOR,
  XError,
  type XAccount,
  type XEnv,
  X_SPEC,
  monthOf,
  readAccount,
  updateAccount,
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

const TWEET_FIELDS = 'created_at,note_tweet,entities,attachments,referenced_tweets,author_id'
const EXPANSIONS =
  'author_id,attachments.media_keys,referenced_tweets.id,referenced_tweets.id.author_id'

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
 * A note for this post written by someone else (the share sheet, which
 * keeps writing to `Input/X`, or the copy of the dailies' posts), in that
 * folder or the one the settings chose: found by `status/<id>` in its
 * `url:` or its card, through the two full-text indexes. A vault-root
 * folder adds nothing, so a note that only links the post is never taken.
 */
async function existingNote(store: NoteStore, folder: string, id: string): Promise<string | null> {
  if (!/^\d+$/.test(id)) {
    return null
  }
  const folders = [X_POSTS_FOLDER, folder].filter((name) => name !== '')
  const status = new RegExp(String.raw`/status/${id}(?!\d)`)
  const hits = await store.containing(`status ${id}`, 10)
  return (
    hits.find(
      (hit) => folders.some((name) => hit.path.startsWith(`${name}/`)) && status.test(hit.source),
    )?.path ?? null
  )
}

interface SyncContext {
  env: XEnv
  store: NoteStore
  files: FileStore | null
  account: XAccount
  /** How the notes are written: the connector's settings. */
  settings: ConnectorSettings
  budget: Budget
  /** Post id to the name of the bookmark folder it sits in. */
  folders: Map<string, string> | null
}

/** Every page of an X list, while the run has budget; each page costs one fetch. */
async function readAll<T>(
  context: SyncContext,
  path: string,
  query: Record<string, string>,
): Promise<T[]> {
  const { env, account, budget } = context
  const items: T[] = []
  let token: string | null = null
  do {
    if (!budget.take()) {
      break
    }
    const params = new URLSearchParams(query)
    if (token !== null) {
      params.set('pagination_token', token)
    }
    const page: { data?: T[]; meta?: { next_token?: string } } = await xGet(
      env,
      account.accessToken,
      path,
      params,
    )
    items.push(...(page.data ?? []))
    token = page.meta?.next_token ?? null
  } while (token !== null)
  return items
}

/** Post id to the bookmark folder it sits in, every folder and every page of each. */
async function readFolders(context: SyncContext): Promise<Map<string, string>> {
  const { account } = context
  const base = `/users/${account.userId}/bookmarks/folders`
  const map = new Map<string, string>()
  for (const folder of await readAll<{ id: string; name: string }>(context, base, {})) {
    const posts = await readAll<{ id: string }>(context, `${base}/${folder.id}`, {
      max_results: String(PAGE_SIZE),
    })
    for (const post of posts) {
      map.set(post.id, folder.name)
    }
    account.monthReads += posts.length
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
  const { store, account, settings } = context
  const { card, url, name, handle, words, createdAt } = await cardOf(context, tweet, page)
  const day = xPostDay(createdAt)
  const captured = localDay(new Date(), account.timeZone)
  let written: { path: string; title: string } | null = null
  for (const title of xPostTitles(xPostTitle(name, handle, words, day), day, tweet.id)) {
    if ((await store.byTitle(title)) !== null) {
      continue
    }
    const source = xPostNoteSource(
      {
        title,
        card,
        url,
        name,
        handle,
        published: createdAt === '' ? null : createdAt.slice(0, 10),
        collection: context.folders?.get(tweet.id) ?? null,
        origin: 'bookmark',
        captured,
      },
      { tags: noteTags(settings), shape: settings },
    )
    const { dir, stem } = renderNotePlacement(
      settings.pattern,
      { title, author: name, handle, date: day ?? '' },
      title,
    )
    for (let ordinal = 1; ordinal <= 5 && written === null; ordinal += 1) {
      const path = [
        settings.folder,
        dir,
        `${collisionStem(noteFileStemForTitle(stem), ordinal)}.md`,
      ]
        .filter((part) => part !== '')
        .join('/')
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
  if (fresh && settings.daily !== false) {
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
    context.folders = await readFolders(context)
  }
  // The list is newest first: once its last post is one already kept, the
  // rest below are too.
  const last = tweets.at(-1)
  const sawKnown = last !== undefined && known.has(last.id)
  for (const tweet of unknown) {
    const elsewhere = await existingNote(context.store, context.settings.folder, tweet.id)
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
  await updateAccount(env.DB, account)
}

/**
 * Put waiting lines into their daily notes, under `heading`, once those
 * exist; lines older than yesterday go.
 */
async function placeDailyLines(
  store: NoteStore,
  account: XAccount,
  heading: string | false,
): Promise<void> {
  if (heading === false) {
    // The link was turned off: lines still waiting from before go too.
    account.pendingDaily = []
    return
  }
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
    const source = appendBlockUnderBacklinkedHeading(daily.source, heading, fresh.join('\n'))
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
  const lease = await takeLease(env.DB, X_SPEC.lease, now)
  if (lease === null) {
    return
  }
  try {
    await runApply(env.DB, store, X_SPEC)
    await runSync(env, store, files, now)
  } finally {
    await dropLease(env.DB, X_SPEC.lease, lease)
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
    settings: await readConnectorSettings(env.DB, X_SPEC),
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
      await readGaps(context)
    }
    await placeDailyLines(store, account, context.settings.daily)
    account.lastError = null
  } catch (cause) {
    account.lastError = cause instanceof Error ? cause.message : String(cause)
    console.warn('X bookmarks:', account.lastError)
  } finally {
    account.lastRunAt = now.toISOString()
    await updateAccount(env.DB, account)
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

/**
 * Read from `start` (null = the top) until a page ends on a post already
 * kept or the list ends. Returns where to go on from when the run stops
 * first (budget, page cap, an error from X), or null when nothing is left:
 * a stop past the newest page leaves a gap of unread older bookmarks that
 * the next runs read through ({@link readGaps}) before it is lost.
 */
async function readThrough(
  context: SyncContext,
  start: string | null,
  maxPages: number,
): Promise<string | null> {
  const { env, account, budget } = context
  let cursor = start
  let pending: string | null = start
  try {
    for (let pages = 0; pages < maxPages; pages += 1) {
      if (!budget.take()) {
        return pending
      }
      const page: XPage = await xGet<XPage>(
        env,
        account.accessToken,
        `/users/${account.userId}/bookmarks`,
        bookmarksQuery(TOP_PAGE_SIZE, cursor),
      )
      const { sawKnown, outOfBudget } = await handlePage(context, page, true)
      if (outOfBudget) {
        // This page's older posts are unwritten: read it again next run.
        return pending
      }
      cursor = page.meta?.next_token ?? null
      if (sawKnown || cursor === null) {
        return null
      }
      pending = cursor
    }
    return pending
  } catch (cause) {
    if (pending !== null) {
      account.gaps.push(pending)
    }
    throw cause
  }
}

/** The newest bookmarks, a few pages at most. */
async function readTop(context: SyncContext): Promise<void> {
  const gap = await readThrough(context, null, 3)
  if (gap !== null) {
    context.account.gaps.push(gap)
  }
}

/** Go on through the gaps earlier runs left, newest first. */
async function readGaps(context: SyncContext): Promise<void> {
  const { account } = context
  while (account.gaps.length > 0 && context.budget.left > 0) {
    const start = account.gaps.pop() ?? null
    const rest = await readThrough(context, start, 3)
    if (rest !== null) {
      account.gaps.push(rest)
      return
    }
  }
}
