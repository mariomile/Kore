import {
  AGENT_IDLE_SECONDS,
  MAX_REGISTRATIONS_PER_DAY,
  REGISTRATION_SECONDS,
  WORKER_VERSION,
} from './limits'
import { OAuthProvider, type OAuthHelpers } from '@cloudflare/workers-oauth-provider'
import { deliveries } from './deliveries'
import { handleApprovals } from './approvals'
import { accessKeyMatches, bearer, handleAuthorize, handleAuthorizeStatus } from './consent'
import { handleLayout, installStoredLayout } from './layout'
import { callerFromProps, connectionOf } from './caller'
import { DeviceRegistry, handleDevices } from './devices'
import { FileStore, handleFiles } from './files'
import { handleStoragePlan } from './storage'
import { LIVE_INSTANCE, liveKey } from './live'
import { iconResponse } from './icon'
import { handleMcp } from './mcp'
import { handleOrganization } from './organization'
import { htmlPage } from './page'
import type { ActivitySend } from './agent-activity'
import { PushRegistry, apnsConfig, type ApnsSend } from './push'
import { retireCopies } from './spelling'
import { NoteStore } from './store'
import { handleSync } from './sync'
import { ALLOWANCE_SPENT, isAllowanceSpent } from './d1-errors'
import { syncBookmarks } from './x-bookmarks'
import { handleX } from './x-routes'
import { handleReadwise, syncReadwise } from './readwise-sync'
import { handleGranola, syncGranola } from './granola-sync'

/**
 * Kore Cloud: the user's vault always on, in their own Cloudflare account.
 *
 * - `/mcp` is the agents' endpoint. Claude and ChatGPT connect through OAuth
 *   (dynamic registration or a client metadata document, PKCE); the owner
 *   approves each one once, under a name and with read or write access, and
 *   every write it makes carries that name. The owner's own tools may send
 *   the owner key itself as `Authorization: Bearer <key>`.
 * - `/sync/*` is the Kore app's two-way sync: the owner key, or the key of a
 *   device that joined with a pairing code (`devices.ts`). `/devices` pairs,
 *   lists and revokes devices; `/agents` lists and revokes connected agents;
 *   `/approvals` lets the app answer one that asks to connect (`approvals.ts`).
 *   The owner key stays in the app.
 * - `/info` is public: the Worker's version, so the app can tell when the
 *   deployed Worker is older than itself. `?wait=N` holds the answer N seconds.
 */
export interface Env {
  DB: D1Database
  OAUTH_KV: KVNamespace
  /** Published pages (Plan 34, later slice); setup creates it, nothing reads it yet. */
  PAGES?: KVNamespace
  /** The vault's owner key, a Worker secret setup generates. */
  KORE_OWNER_KEY: string
  /** The vault's layout as JSON (see `layout.ts`); absent means Kore's default. */
  KORE_VAULT_LAYOUT?: string
  /** The live channel (`live.ts`); absent on a Worker deployed before it existed. */
  LIVE?: DurableObjectNamespace<import('./live').VaultLive>
  /** Attachment blobs (`files.ts`); absent while R2 is not turned on in the account. */
  FILES?: R2Bucket
  /** Installed by the OAuth provider on requests it forwards. */
  OAUTH_PROVIDER: OAuthHelpers
  /** The APNs auth key (`.p8` PEM), its id, team and the iPhone app's bundle id (`push.ts`). */
  APNS_KEY?: string
  APNS_KEY_ID?: string
  APNS_TEAM_ID?: string
  APNS_TOPIC?: string
  /** A fake APNs for local dev, such as `http://127.0.0.1:8798`. */
  APNS_HOST?: string
  /** Tests only: a fake APNs in place of Apple's. */
  APNS_SEND?: ApnsSend
  /** Tests only: a fake APNs for Live Activity pushes (`agent-activity.ts`). */
  ACTIVITY_SEND?: ActivitySend
  /** Tests only: a fake X in place of api.x.com (`x-bookmarks.ts`). */
  X_FETCH?: typeof fetch
  /** Tests only: a fake Readwise in place of readwise.io (`readwise-sync.ts`). */
  READWISE_FETCH?: typeof fetch
  /** Tests only: a fake Granola in place of public-api.granola.ai (`granola-sync.ts`). */
  GRANOLA_FETCH?: typeof fetch
}

let schemaReady: Promise<void> | null = null

function live(env: Env): DurableObjectStub<import('./live').VaultLive> | null {
  return env.LIVE === undefined ? null : env.LIVE.get(env.LIVE.idFromName(LIVE_INSTANCE))
}

/**
 * Wakes every open window after each batch of writes, marks every phone but the writer
 * (`device:<id>`) as behind and asks the live object to push them
 * (`push.ts`), without holding up the response. When `agent` (a connector over
 * MCP, never a device or an import) made the write, the phones hear it is at
 * work (`agent-activity.ts`). Marking runs for every batch, not once per
 * request: a push sent between two batches of one request (an MCP tool, a run
 * log) clears the mark, and the later batch must set it again.
 */
function notifyLive(
  env: Env,
  ctx: ExecutionContext,
  writer: string | null = null,
  agent: string | null = null,
): (seq: number) => void {
  const channel = live(env)
  const pushing = channel !== null && apnsConfig(env) !== null
  return (seq) => {
    if (channel === null) {
      return
    }
    ctx.waitUntil(channel.notify(seq).catch(() => {}))
    if (pushing) {
      ctx.waitUntil(
        new PushRegistry(env.DB)
          .markPending(writer)
          .then(() => channel.schedulePush(agent))
          .catch((cause: unknown) => console.warn('Kore Cloud push failed:', cause)),
      )
    }
  }
}

/** The store, with the schema ensured once per isolate and the vault's layout installed. */
async function storeFor(env: Env, onWrite?: (seq: number) => void): Promise<NoteStore> {
  const store = new NoteStore(env.DB, undefined, onWrite)
  schemaReady ??= store.ensureSchema().catch((cause: unknown) => {
    schemaReady = null
    throw cause
  })
  await schemaReady
  await installStoredLayout(env.DB, env.KORE_VAULT_LAYOUT)
  return store
}

function isAllowedRedirect(uri: unknown): boolean {
  if (typeof uri !== 'string') {
    return false
  }
  try {
    const url = new URL(uri)
    const loopback = ['localhost', '127.0.0.1', '[::1]'].includes(url.hostname)
    return url.protocol === 'https:' || (url.protocol === 'http:' && loopback)
  } catch {
    return false
  }
}

async function registrationGate(
  env: Env,
  clientMetadata: Record<string, unknown>,
): Promise<{ code: string; description: string } | undefined> {
  const uris = clientMetadata.redirect_uris
  if (
    !Array.isArray(uris) ||
    uris.length === 0 ||
    uris.length > 10 ||
    !uris.every(isAllowedRedirect)
  ) {
    return {
      code: 'invalid_redirect_uri',
      description: 'redirect_uris must be https (or loopback http)',
    }
  }
  const store = await storeFor(env)
  if (!(await store.countToday('registrations', MAX_REGISTRATIONS_PER_DAY))) {
    return {
      code: 'access_denied',
      description: 'Too many client registrations today; try tomorrow',
    }
  }
  return undefined
}

const providers = new Map<string, OAuthProvider<Env>>()

/** One provider per origin: its metadata names the Worker's own URL. */
function providerFor(origin: string, env: Env): OAuthProvider<Env> {
  let provider = providers.get(origin)
  if (provider === undefined) {
    provider = new OAuthProvider<Env>({
      apiRoute: '/mcp',
      apiHandler: {
        fetch: async (request, env, ctx) => {
          const caller = callerFromProps(ctx.props, connectionOf(request))
          return await handleMcp(
            request,
            async () => await storeFor(env, notifyLive(env, ctx, null, caller.agent)),
            (work) => ctx.waitUntil(work),
            caller,
          )
        },
      },
      defaultHandler: {
        fetch: async (request, env) => {
          const url = new URL(request.url)
          if (url.pathname === '/authorize/status') {
            await storeFor(env)
            return await handleAuthorizeStatus(request, env)
          }
          if (url.pathname === '/authorize') {
            return await handleAuthorize(request, env, await storeFor(env))
          }
          if (url.pathname === '/agents' || url.pathname.startsWith('/agents/')) {
            return await handleAgents(request, env)
          }
          if (url.pathname === '/icon.png' || url.pathname === '/favicon.ico') {
            return iconResponse()
          }
          if (url.pathname === '/') {
            return htmlPage(
              '<h1>Kore Cloud is running.</h1><p class="muted">Connect an agent to <code>/mcp</code>.</p>',
            )
          }
          return new Response('Not found', { status: 404 })
        },
      },
      authorizeEndpoint: '/authorize',
      tokenEndpoint: '/oauth/token',
      clientRegistrationEndpoint: '/oauth/register',
      clientIdMetadataDocumentEnabled: true,
      refreshTokenTTL: AGENT_IDLE_SECONDS,
      refreshTokenIdleTTL: AGENT_IDLE_SECONDS,
      clientRegistrationTTL: REGISTRATION_SECONDS,
      clientRegistrationCallback: async ({ clientMetadata }) =>
        await registrationGate(env, clientMetadata),
      scopesSupported: ['mcp', 'offline_access'],
      resourceMetadata: { resource: `${origin}/mcp`, authorization_servers: [origin] },
      requiredScopes: ['mcp'],
    })
    providers.set(origin, provider)
  }
  return provider
}

async function isOwner(key: string | null, env: Env): Promise<boolean> {
  return await accessKeyMatches(key, env.KORE_OWNER_KEY)
}

/** Longest app name an owner-key client may give in `x-kore-client`. */
const MAX_CLIENT_NAME = 40

/**
 * Who may sync with `key`, named for the note history (see `WriteRequest.device`),
 * or null when nobody: the owner key (its Mac may name itself with
 * `x-kore-device` to show as seen, and its app with `x-kore-client`, since
 * more than one app can hold that key) or a paired device's key.
 */
async function syncer(key: string | null, request: Request, env: Env): Promise<string | null> {
  const devices = new DeviceRegistry(env.DB)
  if (await isOwner(key, env)) {
    const id = request.headers.get('x-kore-device')
    if (id !== null && id !== '') {
      await devices.seen(id)
    }
    const client = (request.headers.get('x-kore-client') ?? '')
      .replaceAll(/[^\w.-]/g, '')
      .slice(0, MAX_CLIENT_NAME)
    return client === '' ? 'owner' : `owner:${client}`
  }
  const device = await devices.authenticate(key)
  return device === null ? null : `device:${device.id}`
}

async function maySync(key: string | null, request: Request, env: Env): Promise<boolean> {
  return (await syncer(key, request, env)) !== null
}

/**
 * `GET /agents` lists connected agents and `DELETE /agents/<grant>`
 * disconnects one, for the owner and paired devices: a phone that can let an
 * agent in can also show it out.
 */
async function handleAgents(request: Request, env: Env): Promise<Response> {
  await storeFor(env)
  if (!(await maySync(bearer(request), request, env))) {
    return Response.json({ error: 'unauthorized' }, { status: 401 })
  }
  const url = new URL(request.url)
  const oauth = env.OAUTH_PROVIDER
  if (url.pathname === '/agents' && request.method === 'GET') {
    const { items } = await oauth.listUserGrants('owner')
    return Response.json({
      agents: items.map((grant) => {
        const caller = callerFromProps(grant.metadata)
        const { host } = (grant.metadata ?? {}) as { host?: unknown }
        return {
          id: grant.id,
          name: caller.agent,
          access: caller.canWrite ? 'write' : 'read',
          // Grants approved before 0.4.2 carry no host.
          host: typeof host === 'string' ? host : null,
          createdAt: new Date(grant.createdAt * 1000).toISOString(),
        }
      }),
    })
  }
  const id = url.pathname.slice('/agents/'.length)
  if (id !== '' && !id.includes('/') && request.method === 'DELETE') {
    await oauth.revokeGrant(decodeURIComponent(id), 'owner')
    return new Response(null, { status: 204 })
  }
  return Response.json({ error: 'not found' }, { status: 404 })
}

export { VaultLive } from './live'

/**
 * A thrown error would reach the apps as Cloudflare's bare "error code: 1101";
 * this names the cause instead. D1 refuses every query once the free plan's
 * daily reads or writes are spent, until 00:00 UTC.
 */
function failure(cause: unknown): Response {
  if (isAllowanceSpent(cause)) {
    return Response.json(
      { error: ALLOWANCE_SPENT },
      { status: 503, headers: { 'retry-after': '3600' } },
    )
  }
  // The details stay in the Worker's logs: a caller may not have signed in.
  return Response.json(
    { error: 'Kore Cloud hit an error; the Worker logs have the details.' },
    { status: 500 },
  )
}

export default {
  async fetch(request, env, ctx) {
    try {
      return await route(request, env, ctx)
    } catch (cause) {
      console.error(cause)
      return failure(cause)
    }
  },
  /** The cron setup installs (every 15 minutes): the X bookmark, Readwise and Granola syncs. */
  async scheduled(_controller, env, ctx) {
    // Before the syncs, which look their notes up by path; a failure waits for the next run.
    await storeFor(env)
      .then(() => retireCopies(env.DB))
      .catch((cause: unknown) => console.error('copies stay', cause))
    // Each keeps its own error for its status route; one failing never stops the others.
    await Promise.allSettled([syncX(env, ctx), syncHighlights(env, ctx), syncMeetings(env, ctx)])
  },
} satisfies ExportedHandler<Env>

async function syncX(env: Env, ctx: ExecutionContext): Promise<void> {
  const store = await storeFor(env, notifyLive(env, ctx))
  const files =
    env.FILES === undefined ? null : new FileStore(env.DB, undefined, notifyLive(env, ctx))
  await syncBookmarks(env, store, files)
}

async function syncHighlights(env: Env, ctx: ExecutionContext): Promise<void> {
  await syncReadwise(env, await storeFor(env, notifyLive(env, ctx)))
}

async function syncMeetings(env: Env, ctx: ExecutionContext): Promise<void> {
  await syncGranola(env, await storeFor(env, notifyLive(env, ctx)))
}

/** How long to hold an answer, in ms, from the seconds asked for: ten at most. */
function heldFor(wait: string | null): number {
  const seconds = Number(wait)
  return Number.isFinite(seconds) ? Math.min(Math.max(seconds, 0), 10) * 1000 : 0
}

async function route(request: Request, env: Env, ctx: ExecutionContext): Promise<Response> {
  const url = new URL(request.url)
  if (url.pathname === '/info' && request.method === 'GET') {
    // The iPhone's share sheet asks for a late answer: iOS then hands it to
    // Kore, not to the sheet, and that wakes the app to sync the share.
    await new Promise((resolve) => setTimeout(resolve, heldFor(url.searchParams.get('wait'))))
    return Response.json({
      name: 'kore-cloud',
      version: WORKER_VERSION,
      pages: env.PAGES !== undefined,
      files: env.FILES !== undefined,
      push: apnsConfig(env) !== null,
    })
  }
  if (url.pathname === '/sync/live') {
    const channel = live(env)
    if (channel === null) {
      return Response.json({ error: 'not found' }, { status: 404 })
    }
    if (request.headers.get('upgrade')?.toLowerCase() !== 'websocket') {
      return Response.json({ error: 'expected a WebSocket upgrade' }, { status: 426 })
    }
    await storeFor(env)
    if (!(await maySync(liveKey(request), request, env))) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    return await channel.fetch(request)
  }
  if (url.pathname === '/sync/layout') {
    await storeFor(env)
    const key = bearer(request)
    const owner = await isOwner(key, env)
    const device = owner ? null : await new DeviceRegistry(env.DB).authenticate(key)
    if (!owner && device === null) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    return await handleLayout(
      request,
      env.DB,
      env.KORE_VAULT_LAYOUT,
      owner || device?.kind === 'mac',
    )
  }
  if (url.pathname === '/sync/organization') {
    await storeFor(env)
    if (!(await maySync(bearer(request), request, env))) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    return await handleOrganization(request, env.DB, (version) => {
      ctx.waitUntil(
        live(env)
          ?.organized(version)
          .catch(() => {}) ?? Promise.resolve(),
      )
    })
  }
  if (url.pathname.startsWith('/sync/files/')) {
    await storeFor(env)
    const device = await syncer(bearer(request), request, env)
    if (device === null) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    const files = new FileStore(env.DB, undefined, notifyLive(env, ctx, device))
    return await handleFiles(request, files, env.FILES)
  }
  if (url.pathname.startsWith('/sync/')) {
    await storeFor(env)
    const device = await syncer(bearer(request), request, env)
    if (device === null) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    const store = await storeFor(env, notifyLive(env, ctx, device))
    return await handleSync(request, store, device, (changes) =>
      ctx.waitUntil(store.callStats().add(deliveries(changes))),
    )
  }
  if (url.pathname === '/devices' || url.pathname.startsWith('/devices/')) {
    await storeFor(env)
    const key = bearer(request)
    return await handleDevices(
      request,
      env.DB,
      key,
      await isOwner(key, env),
      env.FILES !== undefined,
    )
  }
  if (url.pathname.startsWith('/approvals/')) {
    await storeFor(env)
    return (await maySync(bearer(request), request, env))
      ? await handleApprovals(request, env.DB)
      : Response.json({ error: 'unauthorized' }, { status: 401 })
  }
  if (url.pathname.startsWith('/x/')) {
    const store = await storeFor(env, notifyLive(env, ctx))
    // The sign-in's return is X sending the browser back, checked by its state.
    const signInReturn = url.pathname === '/x/callback'
    if (!signInReturn && (await syncer(bearer(request), request, env)) === null) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    return await handleX(request, env, store, ctx, async () => await syncX(env, ctx))
  }
  if (url.pathname.startsWith('/readwise/')) {
    await storeFor(env)
    if ((await syncer(bearer(request), request, env)) === null) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    return await handleReadwise(
      request,
      env,
      ctx,
      async () => await syncHighlights(env, ctx),
      async () => await storeFor(env, notifyLive(env, ctx)),
    )
  }
  if (url.pathname.startsWith('/granola/')) {
    await storeFor(env)
    if ((await syncer(bearer(request), request, env)) === null) {
      return Response.json({ error: 'unauthorized' }, { status: 401 })
    }
    return await handleGranola(
      request,
      env,
      ctx,
      async () => await syncMeetings(env, ctx),
      async () => await storeFor(env, notifyLive(env, ctx)),
    )
  }
  if (url.pathname === '/storage/plan') {
    await storeFor(env)
    return (await isOwner(bearer(request), env))
      ? await handleStoragePlan(request, env.DB)
      : Response.json({ error: 'unauthorized' }, { status: 401 })
  }
  const key = bearer(request)
  if (
    url.pathname === '/mcp' &&
    key !== null &&
    (await accessKeyMatches(key, env.KORE_OWNER_KEY))
  ) {
    return await handleMcp(
      request,
      async () => await storeFor(env, notifyLive(env, ctx)),
      (work) => ctx.waitUntil(work),
    )
  }
  return await providerFor(url.origin, env).fetch(request, env, ctx)
}
