import { z } from 'zod'
import { ApprovalRegistry, agentAccess } from './approvals'
import { cleanAgentName } from './caller'
import { agentConsentPage, endedPage } from './consent-page'
import { DeviceRegistry } from './devices'
import { MAX_CONSENT_PAGES_PER_DAY } from './limits'
import { escapeHtml, htmlPage } from './page'
import { digest } from './secrets'
import type { NoteStore } from './store'
import type { Env } from './worker'

/**
 * Letting an agent (Claude, ChatGPT) into the vault. It opens `/authorize`,
 * and the vault's owner says yes inside Kore (`approvals.ts`) or, on a device
 * without Kore, by typing a key: the owner key, or the one of a paired device.
 * There are no accounts: holding a key is being the owner, and a paired
 * device already reads and writes every note through sync.
 */

/** The bearer token of a request, or null. */
export function bearer(request: Request): string | null {
  const header = request.headers.get('authorization') ?? ''
  return header.startsWith('Bearer ') ? header.slice('Bearer '.length).trim() : null
}

/**
 * Constant-time comparison of a presented key with the configured one, over
 * their SHA-256 digests so neither length nor content leaks through timing.
 * An unset configured key matches nothing.
 */
export async function accessKeyMatches(
  presented: string | null,
  expected: string | undefined,
): Promise<boolean> {
  if (presented === null || expected === undefined || expected === '') {
    return false
  }
  const [left, right] = await Promise.all([digest(presented), digest(expected)])
  let difference = 0
  for (let index = 0; index < left.length; index += 1) {
    difference |= (left[index] ?? 0) ^ (right[index] ?? 0)
  }
  return difference === 0
}

/** The owner key, or a paired device's key. */
async function mayApprove(key: string, env: Env): Promise<boolean> {
  return (
    (await accessKeyMatches(key, env.KORE_OWNER_KEY)) ||
    (await new DeviceRegistry(env.DB).authenticate(key)) !== null
  )
}

/** The page's form: `kore` finishes what the app allowed, `approve` brings a key instead. */
const consentAnswer = z.discriminatedUnion('decision', [
  z.object({ decision: z.literal('kore'), handle: z.string() }),
  z.object({
    decision: z.literal('approve'),
    handle: z.string(),
    key: z.string(),
    agent: z.string(),
    access: agentAccess,
  }),
  z.object({ decision: z.literal('deny'), handle: z.string() }),
])

/** `/authorize`: `GET` shows the page (`consent-page.ts`), `POST` is its form. */
export async function handleAuthorize(
  request: Request,
  env: Env,
  store: NoteStore,
): Promise<Response> {
  if (request.method === 'GET') {
    return await openConsent(request, env, store)
  }
  if (request.method === 'POST') {
    return await answerConsent(request, env)
  }
  return new Response(null, { status: 405, headers: { allow: 'GET, POST' } })
}

/** `POST /authorize/status`: what the waiting page asks, by its own handle. */
export async function handleAuthorizeStatus(request: Request, env: Env): Promise<Response> {
  if (request.method !== 'POST') {
    return new Response(null, { status: 405, headers: { allow: 'POST' } })
  }
  const form = await request.formData().catch(() => new FormData())
  const handle = form.get('handle') ?? ''
  const status = await new ApprovalRegistry(env.DB).status(handle)
  return Response.json({ status }, { headers: { 'cache-control': 'no-store' } })
}

async function openConsent(request: Request, env: Env, store: NoteStore): Promise<Response> {
  const oauth = env.OAUTH_PROVIDER
  let authRequest
  try {
    authRequest = await oauth.parseAuthRequest(request)
  } catch (cause) {
    const redirectTo = (cause as { redirectTo?: unknown }).redirectTo
    if (typeof redirectTo === 'string') {
      return Response.redirect(redirectTo, 302)
    }
    return htmlPage(
      `<h1>This link does not work</h1><p class="muted">${escapeHtml((cause as Error).message ?? cause)}</p>`,
      400,
    )
  }
  if (!(await store.countToday('consent-pages', MAX_CONSENT_PAGES_PER_DAY))) {
    return htmlPage('<h1>Too many requests today</h1><p class="muted">Try again tomorrow.</p>', 429)
  }
  const details = await oauth.describeConsent(authRequest)
  const consent = await oauth.beginConsent(authRequest)
  const agent = { name: cleanAgentName(details.clientName, 'Agent'), host: details.redirectHost }
  const page = agentConsentPage({
    ...agent,
    origin: new URL(request.url).origin,
    handle: consent.handle,
    approval: await new ApprovalRegistry(env.DB).open(consent.handle, agent),
  })
  consent.headers.forEach((value, name) => {
    if (name.toLowerCase() !== 'content-type') {
      page.headers.append(name, value)
    }
  })
  return page
}

async function answerConsent(request: Request, env: Env): Promise<Response> {
  const oauth = env.OAUTH_PROVIDER
  const approvals = new ApprovalRegistry(env.DB)
  const { data: form } = consentAnswer.safeParse(Object.fromEntries(await request.formData()))
  if (form === undefined) {
    return endedPage()
  }
  const { handle } = form
  if (form.decision === 'deny') {
    await approvals.close(handle)
    const denied = await oauth.denyConsent(request, handle).catch(() => null)
    return denied === null
      ? endedPage()
      : new Response(null, { status: 302, headers: denied.headers })
  }
  // Checked before the handle is spent, so the page can try again.
  const status = await approvals.status(handle)
  if (status !== 'approved' && !(form.decision === 'approve' && status === 'pending')) {
    return endedPage()
  }
  if (form.decision === 'approve' && !(await mayApprove(form.key, env))) {
    return htmlPage(
      '<h1>That key is not right</h1><p class="muted">Go back and paste the key from Kore\'s Settings, Connect Agents.</p>',
      401,
    )
  }
  // Only the browser that opened the page can spend its handle.
  const approved = await oauth
    .approveConsent(request, handle, { scope: ['mcp', 'offline_access'] })
    .catch(() => null)
  const closed = approved === null ? null : await approvals.close(handle)
  const grant =
    form.decision === 'approve' && closed !== null
      ? { agent: cleanAgentName(form.agent, closed.agent), access: form.access }
      : closed
  if (approved === null || grant === null || grant.access === null) {
    return endedPage()
  }
  const props = { agent: grant.agent, access: grant.access }
  const { redirectTo } = await oauth.completeAuthorization({
    request: approved.request,
    userId: 'owner',
    // Where the agent signs in from (claude.ai, chatgpt.com, grok.com): the app
    // shows its logo by this, since the name is the user's to change.
    metadata: { ...props, host: new URL(approved.request.redirectUri).hostname },
    scope: approved.request.scope,
    props,
  })
  approved.headers.set('location', redirectTo)
  return new Response(null, { status: 302, headers: approved.headers })
}
