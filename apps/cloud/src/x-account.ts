import { propertyText } from '@kore/core/connectors/note-shape'
import { collisionStem, noteFileStemForTitle } from '@kore/core/graph/paths'
import { xPostDay } from '@kore/core/x/post-card'
import {
  X_DAILY_SECTION,
  X_NOTE_SHAPE,
  X_POSTS_FOLDER,
  X_TYPE_TAG,
  xTypePageSource,
} from '@kore/core/x/post-note'
import { splitFrontmatter } from '@kore/core/markdown/frontmatter'
import { z } from 'zod'
import { newAccount, readAccount, saveConnection, type ConnectorAccount } from './connector-run'
import {
  CONNECTOR_AUTHORS,
  ensureConnectorType,
  readConnectorSettings,
  type CloudConnectorSpec,
} from './connector-settings'
import type { DailyLine } from './daily-lines'
import type { NoteStore } from './store'
import { meSchema, tokenSchema } from './x-tweet'

/**
 * The connected X account: the owner's own X app signs in with OAuth 2.0
 * PKCE, and the Worker keeps the tokens in D1 `settings`. See `x-bookmarks.ts` for the sync.
 */

const X_API = 'https://api.x.com/2'
const X_AUTHORIZE = 'https://x.com/i/oauth2/authorize'
const SCOPES = 'tweet.read users.read bookmark.read offline.access'

/** Who the vault's history names for every write the sync makes. */
export const X_AUTHOR = CONNECTOR_AUTHORS.x

/**
 * The X block of connector settings. A post's file name may use `{title}`
 * (who wrote it and its first words), `{author}`, `{handle}` and `{date}`
 * (the day it was posted). The defaults are the notes written before.
 */
export const X_SPEC: CloudConnectorSpec = {
  id: 'x',
  connector: { label: 'X', patternFields: ['title', 'author', 'handle', 'date'] },
  defaults: {
    folder: X_POSTS_FOLDER,
    pattern: '{title}',
    type: X_TYPE_TAG,
    tags: [],
    daily: X_DAILY_SECTION,
  },
  shape: X_NOTE_SHAPE,
  typePage: xTypePageSource,
  author: X_AUTHOR,
  table: 'x_posts',
  owns: (source, { sourceId }) => {
    // The post's link as the note's own property, or in the first line of its card: not any link to it.
    const link = `/status/${sourceId}`
    return (
      new RegExp(String.raw`${link}(?!\d)`).test(splitFrontmatter(source).raw ?? '') ||
      new RegExp(String.raw`^- .*${link}\) \[\[`, 'm').test(source)
    )
  },
  fileName: (stem, ordinal) => collisionStem(noteFileStemForTitle(stem), ordinal),
  fieldsOf: (values) => ({
    author: propertyText(values.author),
    handle: propertyText(values.handle).replace(/^@/, ''),
    date: xPostDay(propertyText(values.published)) ?? '',
  }),
}

/** A sign-in started on a device must finish within this. */
const STATE_TTL_SECONDS = 600

/** Posts read in a month before the sync stops itself (X's own spending limit is the real cap). */
export const MONTHLY_READ_CAP = 10_000

/** What the Worker keeps about the connected X account beside what every source does. */
export interface XAccount extends ConnectorAccount {
  clientId: string
  clientSecret: string | null
  accessToken: string
  refreshToken: string
  /** Epoch ms the access token stops working. */
  expiresAt: number
  userId: string
  username: string
  /** The whole list has been read once; from then on only the top. */
  backfilled: boolean
  /**
   * When the last read that got from the top of the list to its goal, in one
   * run, ended: every bookmark from a post known by then down has its note.
   * `null`: none has, so the next one goes to the end of the list.
   */
  readTo: string | null
  /** The page a read stopped on; it only saves reading the ones above again. */
  cursor: string | null
  month: string
  monthReads: number
  /** Daily lines waiting for that day's daily note to exist. */
  pendingDaily: DailyLine[]
}

/** An account as any Worker wrote it: before 0.28.0, `gaps` were the pages of older bookmarks left unread. */
type StoredAccount = Omit<XAccount, 'readTo'> & {
  readTo?: string | null
  imported?: number
  gaps?: string[]
  connectedAt?: number
}

/**
 * An earlier Worker's account goes on from its last run, or reads the whole
 * list once more (X gives the newest 800) when it had left pages unread.
 */
export function upgradeXAccount(stored: StoredAccount): XAccount {
  const { imported, gaps = [], connectedAt: _at, readTo, ...account } = stored
  if (readTo !== undefined) {
    return { ...account, readTo }
  }
  return {
    ...account,
    created: imported ?? account.created,
    cursor: account.backfilled ? null : account.cursor,
    readTo: account.backfilled && gaps.length === 0 ? account.lastRunAt : null,
  }
}

export interface XEnv {
  DB: D1Database
  OAUTH_KV: KVNamespace
  FILES?: R2Bucket
  /** Tests only: X in place of api.x.com. */
  X_FETCH?: typeof fetch
}

export function xFetch(env: XEnv): typeof fetch {
  return env.X_FETCH ?? fetch
}

/** X refused, with the status it answered. */
export class XError extends Error {
  readonly status: number | null

  constructor(message: string, status: number | null = null) {
    super(message)
    this.status = status
  }
}

function base64url(bytes: Uint8Array): string {
  return btoa(String.fromCharCode(...bytes))
    .replaceAll('+', '-')
    .replaceAll('/', '_')
    .replace(/=+$/, '')
}

function randomToken(): string {
  return base64url(crypto.getRandomValues(new Uint8Array(32)))
}

async function challengeFor(verifier: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))
  return base64url(new Uint8Array(digest))
}

const signInSchema = z.object({
  verifier: z.string(),
  clientId: z.string(),
  clientSecret: z.string().nullable(),
  timeZone: z.string(),
})

/** The sign-in URL for the owner's X app, with PKCE; the browser comes back to `/x/callback`. */
export async function startConnect(
  env: XEnv,
  origin: string,
  input: { clientId: string; clientSecret: string | null; timeZone: string },
): Promise<{ authorizeUrl: string; callbackUrl: string }> {
  const state = randomToken()
  const verifier = randomToken()
  const pending: z.infer<typeof signInSchema> = { verifier, ...input }
  await env.OAUTH_KV.put(`x-signin:${state}`, JSON.stringify(pending), {
    expirationTtl: STATE_TTL_SECONDS,
  })
  const callbackUrl = `${origin}/x/callback`
  const query = new URLSearchParams({
    response_type: 'code',
    client_id: input.clientId,
    redirect_uri: callbackUrl,
    scope: SCOPES,
    state,
    code_challenge: await challengeFor(verifier),
    code_challenge_method: 'S256',
  })
  return { authorizeUrl: `${X_AUTHORIZE}?${query.toString()}`, callbackUrl }
}

export async function tokenRequest(
  env: XEnv,
  clientId: string,
  clientSecret: string | null,
  form: Record<string, string>,
): Promise<z.infer<typeof tokenSchema>> {
  const headers: Record<string, string> = { 'content-type': 'application/x-www-form-urlencoded' }
  if (clientSecret !== null) {
    headers.authorization = `Basic ${btoa(`${clientId}:${clientSecret}`)}`
  }
  const response = await xFetch(env)(`${X_API}/oauth2/token`, {
    method: 'POST',
    headers,
    body: new URLSearchParams({ client_id: clientId, ...form }).toString(),
  })
  if (!response.ok) {
    const reason = await response.text()
    throw new XError(`X refused the sign-in (${response.status}): ${reason}`, response.status)
  }
  return tokenSchema.parse(await response.json())
}

/** Finish the sign-in: keep the tokens, learn who signed in, write the X type page. */
export async function finishConnect(
  env: XEnv,
  store: NoteStore,
  origin: string,
  code: string,
  state: string,
): Promise<XAccount> {
  const raw = await env.OAUTH_KV.get(`x-signin:${state}`)
  if (raw === null) {
    throw new XError('This X sign-in expired. Start it again from Kore.')
  }
  await env.OAUTH_KV.delete(`x-signin:${state}`)
  const pending = signInSchema.parse(JSON.parse(raw))
  const token = await tokenRequest(env, pending.clientId, pending.clientSecret, {
    grant_type: 'authorization_code',
    code,
    redirect_uri: `${origin}/x/callback`,
    code_verifier: pending.verifier,
  })
  const { data: user } = await xGet(env, token.access_token, meSchema, '/users/me')
  const previous = await readAccount<XAccount>(env.DB, { spec: X_SPEC, upgrade: upgradeXAccount })
  const { month, monthReads, lastRunAt } = previous ?? {
    month: monthOf(new Date()),
    monthReads: 0,
    lastRunAt: null,
  }
  const progress =
    previous?.userId === user.id
      ? previous
      : { ...newAccount(), pendingDaily: [], backfilled: false, readTo: null, cursor: null }
  const account: XAccount = {
    ...progress,
    clientId: pending.clientId,
    clientSecret: pending.clientSecret,
    accessToken: token.access_token,
    refreshToken: token.refresh_token ?? '',
    expiresAt: Date.now() + token.expires_in * 1000,
    userId: user.id,
    username: user.username,
    timeZone: pending.timeZone,
    month,
    monthReads,
    lastRunAt,
  }
  await saveConnection(env.DB, X_SPEC, account)
  await ensureConnectorType(store, X_SPEC, await readConnectorSettings(env.DB, X_SPEC))
  return account
}

/** Read `path` of X's API, checked against `schema`. */
export async function xGet<Schema extends z.ZodType>(
  env: XEnv,
  token: string,
  schema: Schema,
  path: string,
  query?: URLSearchParams,
): Promise<z.infer<Schema>> {
  const url = `${X_API}${path}${query === undefined ? '' : `?${query.toString()}`}`
  const response = await xFetch(env)(url, { headers: { authorization: `Bearer ${token}` } })
  if (response.status === 429) {
    throw new XError('X asked to slow down; the next run goes on.', response.status)
  }
  if (!response.ok) {
    const reason = await response.text()
    throw new XError(`X answered ${response.status} on ${path}: ${reason}`, response.status)
  }
  const answer = schema.safeParse(await response.json())
  if (!answer.success) {
    throw new XError(`X answered ${path} in a shape Kore can’t read`)
  }
  return answer.data
}

export function monthOf(date: Date): string {
  return date.toISOString().slice(0, 7)
}
