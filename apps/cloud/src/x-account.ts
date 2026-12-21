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
import { applyStatus } from './connector-apply'
import {
  connectorOffers,
  ensureConnectorType,
  readConnectorSettings,
  type CloudConnectorSpec,
} from './connector-settings'
import { deleteSetting, readSetting, saveSetting } from './settings-row'
import type { NoteStore } from './store'
import type { XUser } from './x-tweet'

/**
 * The connected X account: the owner's own X app signs in with OAuth 2.0
 * PKCE, the Worker keeps the tokens in D1 `settings`, and `/x/status` reads
 * them back for the Integrations row. See `x-bookmarks.ts` for the sync.
 */

const X_API = 'https://api.x.com/2'
const X_AUTHORIZE = 'https://x.com/i/oauth2/authorize'
const SCOPES = 'tweet.read users.read bookmark.read offline.access'

/** Who the vault's history names for every write the sync makes. */
export const X_AUTHOR = 'X bookmarks'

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
  lease: 'x:run',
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

const ACCOUNT_KEY = 'x:account'

/** What the Worker keeps about the connected X account (D1 `settings`). */
export interface XAccount {
  clientId: string
  clientSecret: string | null
  accessToken: string
  refreshToken: string
  /** Epoch ms the access token stops working. */
  expiresAt: number
  userId: string
  username: string
  timeZone: string
  /** The whole list has been read once; from then on only the top. */
  backfilled: boolean
  /** Where the first full read stopped, to go on from next run. */
  cursor: string | null
  imported: number
  month: string
  monthReads: number
  lastRunAt: string | null
  lastError: string | null
  /** Daily lines waiting for that day's daily note to exist. */
  pendingDaily: { date: string; line: string }[]
  /** Pagination tokens of older bookmarks a stopped top read left unread, newest last. */
  gaps: string[]
  /** When this sign-in was made: a run saves its copy only while it is still this one. */
  connectedAt: number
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

export class XError extends Error {}

export async function readAccount(db: D1Database): Promise<XAccount | null> {
  const stored = await readSetting<Partial<XAccount> & Omit<XAccount, 'gaps' | 'connectedAt'>>(
    db,
    ACCOUNT_KEY,
  )
  if (stored === null) {
    return null
  }
  const account: XAccount = {
    ...stored,
    gaps: stored.gaps ?? [],
    connectedAt: stored.connectedAt ?? 0,
  }
  if (stored.connectedAt === undefined) {
    // Saved by Worker 0.10.0, before runs matched on the sign-in: stamp it once.
    await saveAccount(db, account)
  }
  return account
}

export async function saveAccount(db: D1Database, account: XAccount): Promise<void> {
  await saveSetting(db, ACCOUNT_KEY, account)
}

/**
 * Save a run's copy of the account, only over the same sign-in: a
 * disconnect or a new sign-in made while the run went on wins.
 */
export async function updateAccount(db: D1Database, account: XAccount): Promise<void> {
  await db
    .prepare(
      `UPDATE settings SET value = ?2, updated_at = ?3
       WHERE name = ?1 AND json_extract(value, '$.connectedAt') = ?4`,
    )
    .bind(ACCOUNT_KEY, JSON.stringify(account), new Date().toISOString(), account.connectedAt)
    .run()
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

interface PendingSignIn {
  verifier: string
  clientId: string
  clientSecret: string | null
  timeZone: string
}

/** The sign-in URL for the owner's X app, with PKCE; the browser comes back to `/x/callback`. */
export async function startConnect(
  env: XEnv,
  origin: string,
  input: { clientId: string; clientSecret: string | null; timeZone: string },
): Promise<{ authorizeUrl: string; callbackUrl: string }> {
  const state = randomToken()
  const verifier = randomToken()
  const pending: PendingSignIn = { verifier, ...input }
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

interface TokenAnswer {
  access_token: string
  refresh_token?: string
  expires_in: number
}

export async function tokenRequest(
  env: XEnv,
  clientId: string,
  clientSecret: string | null,
  form: Record<string, string>,
): Promise<TokenAnswer> {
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
    throw new XError(`X refused the sign-in (${response.status}): ${await response.text()}`)
  }
  return (await response.json()) as TokenAnswer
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
  const pending = JSON.parse(raw) as PendingSignIn
  const token = await tokenRequest(env, pending.clientId, pending.clientSecret, {
    grant_type: 'authorization_code',
    code,
    redirect_uri: `${origin}/x/callback`,
    code_verifier: pending.verifier,
  })
  const me = await xGet<{ data: XUser }>(env, token.access_token, '/users/me')
  const previous = await readAccount(env.DB)
  const sameUser = previous?.userId === me.data.id
  const account: XAccount = {
    clientId: pending.clientId,
    clientSecret: pending.clientSecret,
    accessToken: token.access_token,
    refreshToken: token.refresh_token ?? '',
    expiresAt: Date.now() + token.expires_in * 1000,
    userId: me.data.id,
    username: me.data.username,
    timeZone: pending.timeZone,
    backfilled: sameUser ? previous.backfilled : false,
    cursor: sameUser ? previous.cursor : null,
    imported: sameUser ? previous.imported : 0,
    month: previous?.month ?? monthOf(new Date()),
    monthReads: previous?.monthReads ?? 0,
    lastRunAt: previous?.lastRunAt ?? null,
    lastError: null,
    pendingDaily: sameUser ? previous.pendingDaily : [],
    gaps: sameUser ? previous.gaps : [],
    connectedAt: Date.now(),
  }
  await saveAccount(env.DB, account)
  await ensureConnectorType(store, X_SPEC, await readConnectorSettings(env.DB, X_SPEC))
  return account
}

export async function disconnect(db: D1Database): Promise<void> {
  await deleteSetting(db, ACCOUNT_KEY)
}

/** What the apps show on the X row of Integrations. */
export async function xStatus(db: D1Database): Promise<Record<string, unknown>> {
  const account = await readAccount(db)
  if (account === null) {
    return { connected: false }
  }
  return {
    connected: true,
    settings: await readConnectorSettings(db, X_SPEC),
    offers: connectorOffers(X_SPEC),
    ...(await applyStatus(db, X_SPEC)),
    username: account.username,
    backfilled: account.backfilled,
    imported: account.imported,
    monthReads: account.monthReads,
    monthReadCap: MONTHLY_READ_CAP,
    lastRunAt: account.lastRunAt,
    lastError: account.lastError,
  }
}

export async function xGet<T>(
  env: XEnv,
  token: string,
  path: string,
  query?: URLSearchParams,
): Promise<T> {
  const url = `${X_API}${path}${query === undefined ? '' : `?${query.toString()}`}`
  const response = await xFetch(env)(url, { headers: { authorization: `Bearer ${token}` } })
  if (response.status === 429) {
    throw new XError('X asked to slow down; the next run goes on.')
  }
  if (!response.ok) {
    throw new XError(`X answered ${response.status} on ${path}: ${await response.text()}`)
  }
  return (await response.json()) as T
}

export function monthOf(date: Date): string {
  return date.toISOString().slice(0, 7)
}

/** `YYYY-MM-DD` of `date` where the owner lives. */
export function localDay(date: Date, timeZone: string): string {
  try {
    return new Intl.DateTimeFormat('en-CA', { timeZone }).format(date)
  } catch {
    return date.toISOString().slice(0, 10)
  }
}
