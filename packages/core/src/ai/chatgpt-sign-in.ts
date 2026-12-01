import { z } from 'zod'
import { KoreError } from '../errors'
import {
  deleteSecret,
  getJsonSecret,
  getSecret,
  setJsonSecret,
  setSecret,
} from '../secrets/keychain'
import { startLoopbackListener, waitForLoopbackRedirect } from '../oauth/loopback'

/**
 * Sign in with ChatGPT (OpenAI's token sharing for open-source apps): the
 * user's Plus/Pro plan pays for Kore's chat instead of an API key. OAuth 2.0
 * authorization code + PKCE against auth.openai.com with a `127.0.0.1`
 * loopback redirect, then plain bearer calls to the public Responses API.
 * Spec: https://developers.openai.com/siwc/token-sharing-open-source/sign-in
 *
 * Tokens live in the OS keychain only (one JSON entry); nothing reaches the
 * settings document or the vault.
 */

const AUTHORIZE_URL = 'https://auth.openai.com/api/accounts/authorize'
const TOKEN_URL = 'https://auth.openai.com/api/accounts/oauth/token'
const REVOKE_URL = 'https://auth.openai.com/api/accounts/oauth/revoke'
const MODELS_URL = 'https://api.openai.com/v1/models'

/** The audience every token is minted for. */
const RESOURCE = 'https://api.openai.com/v1'

/** Identity plus plan usage. */
const SCOPES = 'openid profile email offline_access resource.invoke chatgpt.tokens.use.direct'

/** The scope that actually grants plan usage. */
const PLAN_SCOPE = 'chatgpt.tokens.use.direct'

/** The client a first sign-in registers through; OpenAI then issues our own. */
const REGISTRATION_CLIENT_ID = 'dynamic_agent_client'

const AGENT_NAME = 'Kore'
const CALLBACK_PATH = '/auth/callback'
const PREFERRED_PORT = 1455

/** Refresh this long before expiry so a request never races the deadline. */
const REFRESH_MARGIN_MS = 5 * 60 * 1000

const SESSION_SECRET = 'chatgpt-plan-session'

/** The per-device host id the agent registration is bound to. Survives sign-out. */
const HOST_ID_SECRET = 'chatgpt-plan-host-id'

/**
 * The client id OpenAI issued at the first sign-in, reused by every later
 * one (OpenAI's rule: register once per host). Survives sign-out too.
 */
const CLIENT_ID_SECRET = 'chatgpt-plan-client-id'

const sessionSchema = z.object({
  clientId: z.string().min(1),
  accessToken: z.string().min(1),
  refreshToken: z.string().min(1),
  idToken: z.string(),
  expiresAtMs: z.number(),
  scopes: z.array(z.string()),
  email: z.string().nullable(),
})

/** A signed-in ChatGPT plan session, as kept in the keychain. */
export type ChatGptSession = z.infer<typeof sessionSchema>

const tokenResponseSchema = z.object({
  access_token: z.string().min(1),
  refresh_token: z.string().min(1),
  id_token: z.string().optional(),
  expires_in: z.number(),
  scope: z.string().optional(),
})

const modelEntrySchema = z
  .object({
    id: z.string().optional(),
    slug: z.string().optional(),
    visibility: z.string().optional(),
  })
  .passthrough()

/**
 * The model list as the plan route answers it. The public API shape is
 * `{ data: [{ id }] }`; the plan route has also been seen without `data`, so
 * `models: [{ slug }]` is read too and anything else yields no models.
 */
const modelsResponseSchema = z
  .object({
    data: z.array(modelEntrySchema).optional(),
    models: z.array(modelEntrySchema).optional(),
  })
  .passthrough()

/** How the host shows the OpenAI sign-in page and takes it away again. */
export interface ChatGptSignInBrowser {
  open: (url: string) => Promise<void>
  close: () => Promise<void>
}

function base64Url(bytes: Uint8Array): string {
  let binary = ''
  for (const byte of bytes) {
    binary += String.fromCodePoint(byte)
  }
  return btoa(binary).replaceAll('+', '-').replaceAll('/', '_').replace(/=+$/u, '')
}

function randomToken(): string {
  return base64Url(crypto.getRandomValues(new Uint8Array(32)))
}

async function pkceChallenge(verifier: string): Promise<string> {
  const digest = await crypto.subtle.digest('SHA-256', new TextEncoder().encode(verifier))
  return base64Url(new Uint8Array(digest))
}

/** The stable, opaque host id (a UUID URN), created on first use. */
async function hostId(): Promise<string> {
  const existing = await getSecret(HOST_ID_SECRET)
  if (existing !== null) {
    return existing
  }
  const created = `urn:uuid:${crypto.randomUUID()}`
  await setSecret(HOST_ID_SECRET, created)
  return created
}

/**
 * The email in an ID token, for display only ("Signed in as …"). The token
 * came straight from the token endpoint over TLS; nothing is authorized on
 * this claim, so its signature is not checked here.
 */
function displayEmail(idToken: string): string | null {
  const payload = idToken.split('.')[1]
  if (payload === undefined) {
    return null
  }
  try {
    const json: unknown = JSON.parse(atob(payload.replaceAll('-', '+').replaceAll('_', '/')))
    const parsed = z.object({ email: z.string() }).safeParse(json)
    return parsed.success ? parsed.data.email : null
  } catch {
    return null
  }
}

/** OAuth error codes that mean the grant is gone for good: sign in again. */
const DEAD_GRANT_ERRORS = new Set([
  'invalid_grant',
  'invalid_refresh_token',
  'token_expired',
  'refresh_token_expired',
  'refresh_token_invalidated',
  'refresh_token_reused',
])

/** A token-endpoint refusal, with the OAuth `error` code when one came back. */
class TokenRequestError extends KoreError {
  readonly code: string | null

  constructor(code: string | null, status: number) {
    super('auth', `ChatGPT sign-in failed (${code ?? status}).`)
    this.code = code
  }
}

async function tokenRequest(
  fetchFn: typeof fetch,
  fields: Record<string, string>,
): Promise<z.infer<typeof tokenResponseSchema>> {
  const response = await fetchFn(TOKEN_URL, {
    method: 'POST',
    headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
    body: new URLSearchParams({ ...fields, resource: RESOURCE }).toString(),
  })
  const body: unknown = await response.json().catch(() => null)
  if (!response.ok) {
    const error = z.object({ error: z.string() }).safeParse(body)
    throw new TokenRequestError(error.success ? error.data.error : null, response.status)
  }
  return tokenResponseSchema.parse(body)
}

function sessionFrom(
  clientId: string,
  tokens: z.infer<typeof tokenResponseSchema>,
  previous: ChatGptSession | null,
): ChatGptSession {
  const idToken = tokens.id_token ?? previous?.idToken ?? ''
  return {
    clientId,
    accessToken: tokens.access_token,
    refreshToken: tokens.refresh_token,
    idToken,
    expiresAtMs: Date.now() + tokens.expires_in * 1000,
    scopes: tokens.scope?.split(' ').filter((scope) => scope !== '') ?? previous?.scopes ?? [],
    email: displayEmail(idToken) ?? previous?.email ?? null,
  }
}

/** The stored session, or `null` when signed out. */
export async function chatGptSession(): Promise<ChatGptSession | null> {
  return await getJsonSecret(SESSION_SECRET, sessionSchema)
}

/**
 * Run the whole sign-in: open the loopback listener, show OpenAI's page,
 * wait for the redirect, check `state`, exchange the code, and keep the
 * session. Rejects when the user declines, the plan scope isn't granted, or
 * the redirect never comes (the listener gives up after five minutes).
 */
export async function signInWithChatGpt(
  browser: ChatGptSignInBrowser,
  fetchFn: typeof fetch,
): Promise<ChatGptSession> {
  const issuedClientId = await getSecret(CLIENT_ID_SECRET)
  const port = await startLoopbackListener(PREFERRED_PORT, CALLBACK_PATH)
  const redirectUri = `http://127.0.0.1:${port}${CALLBACK_PATH}`
  const state = randomToken()
  const verifier = randomToken()
  const params = new URLSearchParams({
    client_id: issuedClientId ?? REGISTRATION_CLIENT_ID,
    ext_agent_host_id: await hostId(),
    response_type: 'code',
    redirect_uri: redirectUri,
    scope: SCOPES,
    resource: RESOURCE,
    state,
    nonce: randomToken(),
    code_challenge_method: 'S256',
    code_challenge: await pkceChallenge(verifier),
  })
  if (issuedClientId === null) {
    params.set('agent_name_hint', AGENT_NAME)
  }

  let query: URLSearchParams
  try {
    await browser.open(`${AUTHORIZE_URL}?${params.toString()}`)
    query = new URLSearchParams(await waitForLoopbackRedirect(port))
  } finally {
    await browser.close().catch(() => {})
  }

  if (query.get('state') !== state) {
    throw new KoreError('auth', 'ChatGPT sign-in was interrupted. Try again.')
  }
  if (query.get('error') !== null) {
    throw new KoreError('auth', 'ChatGPT sign-in was cancelled.')
  }
  const code = query.get('code')
  // A first sign-in learns its issued client id here; a returning one may
  // omit it, and must never be switched to a different one.
  const clientId = query.get('client_id') ?? issuedClientId
  if (code === null || clientId === null || clientId === REGISTRATION_CLIENT_ID) {
    throw new KoreError('auth', 'ChatGPT sign-in returned an incomplete answer. Try again.')
  }
  if (issuedClientId !== null && clientId !== issuedClientId) {
    throw new KoreError('auth', 'ChatGPT sign-in answered for a different app. Try again.')
  }

  const tokens = await tokenRequest(fetchFn, {
    grant_type: 'authorization_code',
    client_id: clientId,
    code,
    code_verifier: verifier,
    redirect_uri: redirectUri,
  })
  const session = sessionFrom(clientId, tokens, null)
  if (!session.scopes.includes(PLAN_SCOPE)) {
    throw new KoreError(
      'auth',
      'This ChatGPT account can’t share its plan with Kore (Plus or Pro needed).',
    )
  }
  await setSecret(CLIENT_ID_SECRET, clientId)
  await setJsonSecret(SESSION_SECRET, session)
  return session
}

/**
 * The refresh in flight, shared by concurrent callers: refresh tokens
 * rotate, so a second refresh with the same token would be refused as
 * reused and sign the user out.
 */
let refreshInFlight: Promise<string | null> | null = null

async function refreshSession(
  session: ChatGptSession,
  fetchFn: typeof fetch,
): Promise<string | null> {
  let tokens: z.infer<typeof tokenResponseSchema>
  try {
    tokens = await tokenRequest(fetchFn, {
      grant_type: 'refresh_token',
      client_id: session.clientId,
      refresh_token: session.refreshToken,
    })
  } catch (cause) {
    // Only a grant OpenAI says is dead signs out; an outage or a rate
    // limit keeps the session for the next attempt.
    if (
      cause instanceof TokenRequestError &&
      cause.code !== null &&
      DEAD_GRANT_ERRORS.has(cause.code)
    ) {
      await deleteSecret(SESSION_SECRET)
      return null
    }
    throw cause
  }
  const refreshed = sessionFrom(session.clientId, tokens, session)
  await setJsonSecret(SESSION_SECRET, refreshed)
  return refreshed.accessToken
}

/**
 * A usable access token for the signed-in plan, refreshed (and the rotated
 * refresh token kept) when it is close to expiry. `null` when signed out; a
 * refresh OpenAI refuses for good signs out, so the next attempt asks again.
 */
export async function chatGptAccessToken(fetchFn: typeof fetch): Promise<string | null> {
  const session = await chatGptSession()
  if (session === null) {
    return null
  }
  if (session.expiresAtMs - REFRESH_MARGIN_MS > Date.now()) {
    return session.accessToken
  }
  refreshInFlight ??= refreshSession(session, fetchFn).finally(() => {
    refreshInFlight = null
  })
  return await refreshInFlight
}

/** The model slugs this plan may use, in OpenAI's listing order. */
export async function chatGptModels(accessToken: string, fetchFn: typeof fetch): Promise<string[]> {
  const response = await fetchFn(MODELS_URL, {
    headers: { Authorization: `Bearer ${accessToken}` },
  })
  if (!response.ok) {
    throw new KoreError('network', `Couldn’t list ChatGPT models (${response.status}).`)
  }
  const parsed = modelsResponseSchema.safeParse(await response.json())
  if (!parsed.success) {
    return []
  }
  return [...(parsed.data.data ?? []), ...(parsed.data.models ?? [])]
    .filter((model) => model.visibility === undefined || model.visibility === 'list')
    .flatMap((model) => {
      const id = model.id ?? model.slug
      return id === undefined ? [] : [id]
    })
}

/**
 * Connect the ChatGPT plan for a new provider entry: reuse a live session or
 * sign in, then pick the model to store. The plan's model list only refines
 * the choice; when it can't be read, `wantedModel` stands.
 */
export async function connectChatGpt(
  browser: ChatGptSignInBrowser,
  fetchFn: typeof fetch,
  wantedModel: string,
): Promise<string> {
  let accessToken = await chatGptAccessToken(fetchFn)
  if (accessToken === null) {
    await signInWithChatGpt(browser, fetchFn)
    accessToken = await chatGptAccessToken(fetchFn)
  }
  if (accessToken === null) {
    throw new KoreError('auth', 'ChatGPT sign-in did not complete. Try again.')
  }
  const models = await chatGptModels(accessToken, fetchFn).catch((): string[] => [])
  return models.length === 0 || models.includes(wantedModel)
    ? wantedModel
    : (models[0] ?? wantedModel)
}

/**
 * Sign out: revoke the refresh token at OpenAI (best effort, an already
 * invalid token answers 200 too) and forget the session.
 */
export async function signOutOfChatGpt(fetchFn: typeof fetch): Promise<void> {
  const session = await chatGptSession()
  if (session !== null) {
    await fetchFn(REVOKE_URL, {
      method: 'POST',
      headers: { 'Content-Type': 'application/x-www-form-urlencoded' },
      body: new URLSearchParams({
        token: session.refreshToken,
        token_type_hint: 'refresh_token',
        client_id: session.clientId,
      }).toString(),
    }).catch(() => null)
  }
  await deleteSecret(SESSION_SECRET)
}
