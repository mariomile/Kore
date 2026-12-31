import { xPostDay } from '@kore/core/x/post-card'
import {
  X_POSTS_FOLDER,
  xDailyLine,
  xPostNoteSource,
  xPostTitle,
  xPostTitles,
} from '@kore/core/x/post-note'
import type { z } from 'zod'
import { knownSince } from './connector-notes'
import {
  createNote,
  forgetFailed,
  recognizeNote,
  saveProgress,
  tryItem,
  type CloudConnector,
  type Run,
} from './connector-run'
import { noteTags } from './connector-settings'
import { localDay } from './daily-lines'
import type { FileStore } from './files'
import type { NoteStore, StoredNote } from './store'
import {
  MONTHLY_READ_CAP,
  monthOf,
  tokenRequest,
  upgradeXAccount,
  X_SPEC,
  XError,
  xGet,
  type XAccount,
  type XEnv,
} from './x-account'
import { cardOf, fetchesFor } from './x-card'
import { handleXSignIn } from './x-routes'
import { foldersSchema, pageSchema, readTweet, statusUrl, type XPage, type XTweet } from './x-tweet'

/**
 * X bookmarks into the vault: every post the owner bookmarks on X becomes a
 * note of the X type in `Input/X`, written by the Worker so it lands with the
 * Mac asleep. The run and most routes are every source's (`./connector-run`,
 * `./connector-routes`); the sign-in is X's own (`./x-routes`).
 *
 * The first read takes the whole list, the later ones only what is new at the
 * top. X has no bookmark webhook, so this polls.
 *
 * Money: X bills every post read ($0.001 for the app owner's own bookmarks).
 * A page is read again only until the posts the last finished read had
 * reached, folders only when a new post arrived, and a monthly read cap stops
 * a runaway loop well before the owner's spending limit. A note is never
 * touched again after it is written: an unbookmark leaves it, and the user's
 * own words under it.
 */

/**
 * Outside fetches one run may make: Workers Free allows 50 per invocation,
 * kept under it with room for the token refresh.
 */
const FETCH_BUDGET = 40
/** What the folders leave of it: with many folders, posts still get written. */
const POSTS_RESERVE = 10

const PAGE_SIZE = 100
/** The newest pages, which every run reads, are small; past them a long read goes on in whole pages. */
const TOP_PAGE_SIZE = 20
const TOP_PAGES = 3

const POST_FIELDS = {
  'tweet.fields': 'created_at,note_tweet,entities,attachments,referenced_tweets,author_id',
  expansions:
    'author_id,attachments.media_keys,referenced_tweets.id,referenced_tweets.id.author_id',
  'user.fields': 'name,username,profile_image_url',
  'media.fields': 'type,url,preview_image_url',
}

/** One run's spending of outside fetches. */
class Budget {
  #left = FETCH_BUDGET

  get left(): number {
    return this.#left
  }

  take(): boolean {
    if (this.#left === 0) {
      return false
    }
    this.#left -= 1
    return true
  }
}

interface XRun extends Run<XAccount> {
  readonly env: XEnv
  readonly files: FileStore | null
  readonly budget: Budget
  /** Post id to the name of the bookmark folder it sits in, once read. */
  folders: Map<string, string> | null
}

async function get<Schema extends z.ZodType>(
  { env, account }: XRun,
  schema: Schema,
  path: string,
  query: Record<string, string>,
): Promise<z.infer<Schema>> {
  return await xGet(env, account.accessToken, schema, path, new URLSearchParams(query))
}

/**
 * A note for this post written by someone else (the share sheet, which
 * keeps writing to `Input/X`, or the copy of the dailies' posts), in that
 * folder or the one the settings chose: found by `status/<id>` in its
 * `url:` or its card, through the two full-text indexes. A vault-root
 * folder adds nothing, so a note that only links the post is never taken.
 */
async function existingNote({ store, settings }: XRun, id: string): Promise<StoredNote | null> {
  const folders = [X_POSTS_FOLDER, settings.folder].filter((name) => name !== '')
  const status = new RegExp(String.raw`/status/${id}(?!\d)`)
  const hits = await store.containing(`status ${id}`, 10)
  return (
    hits.find(
      (hit) => folders.some((name) => hit.path.startsWith(`${name}/`)) && status.test(hit.source),
    ) ?? null
  )
}

/** Every page of a folder list, while the run has fetches to spare; each page costs one. */
async function readAll(
  run: XRun,
  path: string,
  query: Record<string, string>,
): Promise<z.infer<typeof foldersSchema>['data']> {
  const items: z.infer<typeof foldersSchema>['data'] = []
  let token: string | undefined
  do {
    if (run.budget.left <= POSTS_RESERVE || !run.budget.take()) {
      break
    }
    const next = token === undefined ? {} : { pagination_token: token }
    const page = await get(run, foldersSchema, path, { ...query, ...next })
    items.push(...page.data)
    token = page.meta?.next_token
  } while (token !== undefined)
  return items
}

/** Post id to the bookmark folder it sits in, every folder and every page of each. */
async function readFolders(run: XRun): Promise<Map<string, string>> {
  const { account } = run
  const base = `/users/${account.userId}/bookmarks/folders`
  const map = new Map<string, string>()
  for (const folder of await readAll(run, base, {})) {
    const posts = await readAll(run, `${base}/${folder.id}`, { max_results: String(PAGE_SIZE) })
    for (const post of posts) {
      map.set(post.id, folder.name)
    }
    account.monthReads += posts.length
  }
  return map
}

/** Write one post's note, its card drawn. */
async function writePost(run: XRun, tweet: XTweet, page: XPage): Promise<void> {
  const { store, account, settings, folders } = run
  const { card, url, name, handle, words, createdAt } = await cardOf(run, tweet, page)
  const day = xPostDay(createdAt)
  const captured = localDay(new Date(), account.timeZone)
  let title = ''
  // The daily note links a post by its title, so no two notes share one.
  for (title of xPostTitles(xPostTitle(name, handle, words, day), day, tweet.id)) {
    if ((await store.byTitle(title)) === null) {
      break
    }
  }
  const source = xPostNoteSource(
    {
      title,
      card,
      url,
      name,
      handle,
      published: createdAt === '' ? null : createdAt.slice(0, 10),
      collection: folders?.get(tweet.id) ?? null,
      origin: 'bookmark',
      captured,
    },
    { tags: noteTags(settings), shape: settings },
  )
  const fields = { title, author: name, handle, date: day ?? '' }
  await createNote(run, { id: tweet.id, title, fields, source })
  // The first import is history, not today's.
  if (account.backfilled && settings.daily !== false) {
    account.pendingDaily.push({ date: captured, line: xDailyLine(title) })
  }
}

/** Give one post of `page` its note, unless the vault has one; false when this run has no fetches left for it. */
async function bringInPost(run: XRun, post: XPage['data'][number], page: XPage): Promise<boolean> {
  let affordable = true
  await tryItem(run, { id: post.id, name: statusUrl('i', post.id) }, async () => {
    const tweet = readTweet(post)
    const elsewhere = await existingNote(run, tweet.id)
    if (elsewhere !== null) {
      await recognizeNote(run, { id: tweet.id, title: elsewhere.title }, elsewhere)
      return
    }
    affordable = run.budget.left >= fetchesFor(tweet)
    if (affordable) {
      await writePost(run, tweet, page)
    }
  })
  return affordable
}

/**
 * Give every new post on a page its note. Answers whether the run could
 * afford them all, and whether the page ends where the last finished read had
 * been: on two posts known by then, since one alone may be an old post
 * bookmarked again.
 */
async function handlePage(
  run: XRun,
  page: XPage,
): Promise<{ finished: boolean; reached: boolean }> {
  const { db, spec, account } = run
  account.monthReads += page.data.length
  const known = await knownSince(
    db,
    spec,
    page.data.map(({ id }) => id),
  )
  for (const { id, at } of account.failed) {
    known.set(id, at)
  }
  const unknown = page.data.filter(({ id }) => !known.has(id))
  if (unknown.length > 0) {
    run.folders ??= await readFolders(run)
  }
  for (const post of unknown) {
    if (!(await bringInPost(run, post, page))) {
      return { finished: false, reached: false }
    }
  }
  const { readTo } = account
  const last = page.data.slice(-2).map(({ id }) => known.get(id))
  const reached =
    readTo !== null && last.length > 0 && last.every((at) => at !== undefined && at <= readTo)
  return { finished: true, reached }
}

/** One page of the bookmarks, newest first, from where the read is. */
async function bookmarksPage(run: XRun, size: number): Promise<XPage> {
  const { account } = run
  const { cursor, userId } = account
  try {
    return await get(run, pageSchema, `/users/${userId}/bookmarks`, {
      ...POST_FIELDS,
      max_results: String(size),
      ...(cursor === null ? {} : { pagination_token: cursor }),
    })
  } catch (cause) {
    if (cause instanceof XError && cause.status === 400) {
      // X no longer knows the page: the next run reads from the top.
      account.cursor = null
    }
    throw cause
  }
}

/**
 * Read down the list to where the last finished read had been, or to its end.
 * A run that stops first (out of fetches, an error from X, the monthly cap)
 * leaves the page to go on from. What it read then never counts as reached:
 * only a read from the top to its goal in one run does, so a list that changed
 * between two runs hides nothing.
 */
async function readBookmarks(run: XRun): Promise<void> {
  const { account, budget } = run
  let fromTop = account.cursor === null
  let pages = 0
  while (account.monthReads < MONTHLY_READ_CAP && budget.take()) {
    const top = account.readTo !== null && pages < TOP_PAGES
    const page = await bookmarksPage(run, top ? TOP_PAGE_SIZE : PAGE_SIZE)
    const { finished, reached } = await handlePage(run, page)
    if (!finished) {
      return
    }
    pages += 1
    account.cursor = reached ? null : (page.meta?.next_token ?? null)
    if (account.cursor !== null) {
      continue
    }
    if (fromTop) {
      account.readTo = new Date().toISOString()
      account.backfilled = true
      return
    }
    fromTop = true
    pages = 0
  }
}

/** Have a month's count and an access token that hold for this run; throws at the monthly cap. */
async function getReady(run: XRun): Promise<void> {
  const { env, account, now, budget } = run
  if (account.month !== monthOf(now)) {
    account.month = monthOf(now)
    account.monthReads = 0
  }
  if (account.monthReads >= MONTHLY_READ_CAP) {
    throw new XError(
      `Stopped at ${MONTHLY_READ_CAP} posts read this month; it starts again next month.`,
    )
  }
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
  await saveProgress(run)
}

/** X, with what one Worker invocation may ask of it. */
export function xSource(env: XEnv, files: FileStore | null): CloudConnector<XAccount> {
  const budget = new Budget()
  const start = async (run: Run<XAccount>): Promise<XRun> => {
    const started: XRun = { ...run, env, files, budget, folders: null }
    await getReady(started)
    return started
  }
  return {
    spec: X_SPEC,
    upgrade: upgradeXAccount,
    status: ({ username, backfilled, created, monthReads }) => ({
      username,
      backfilled,
      imported: created,
      monthReads,
      monthReadCap: MONTHLY_READ_CAP,
    }),
    route: async (request: Request, store: NoteStore, startSync: () => void) =>
      await handleXSignIn(request, env, store, startSync),
    read: async (run) => await readBookmarks(await start(run)),
    /** Read by id, without the folders: only these posts are billed. */
    async retry(run, ids) {
      const started = await start(run)
      budget.take()
      const page = await get(started, pageSchema, '/tweets', { ...POST_FIELDS, ids: ids.join(',') })
      run.account.monthReads += page.data.length
      for (const id of ids) {
        const post = page.data.find((sent) => sent.id === id)
        if (post === undefined) {
          // Deleted on X.
          forgetFailed(run, id)
        } else if (budget.left >= POSTS_RESERVE) {
          await bringInPost(started, post, page)
        }
      }
    },
    dailyLine: async (_run, { line }) => line,
  }
}
