import { handleApplyPost } from './connector-apply'
import { handleSettingsPut } from './connector-settings'
import { consentPage, escapeHtml } from './consent'
import type { NoteStore } from './store'
import {
  XError,
  type XEnv,
  X_SPEC,
  disconnect,
  finishConnect,
  startConnect,
  xStatus,
} from './x-account'

/**
 * `/x/*`, the X bookmark sync (`x-bookmarks.ts`): connect, status, sync now
 * and disconnect for the owner and paired devices (the Worker checks the key
 * first), and `/x/callback`, X sending the browser back, checked by its state.
 */
export async function handleX(
  request: Request,
  env: XEnv,
  store: NoteStore,
  ctx: ExecutionContext,
  sync: () => Promise<void>,
): Promise<Response> {
  const url = new URL(request.url)
  if (url.pathname === '/x/callback' && request.method === 'GET') {
    const code = url.searchParams.get('code')
    const state = url.searchParams.get('state')
    if (code === null || state === null) {
      return consentPage(
        '<h1>X sign-in cancelled.</h1><p class="muted">Start it again from Kore.</p>',
      )
    }
    try {
      const account = await finishConnect(env, store, url.origin, code, state)
      ctx.waitUntil(sync().catch((cause: unknown) => console.warn('X bookmarks:', cause)))
      return consentPage(
        `<h1>X connected.</h1><p class="muted">@${account.username.replaceAll(/\W/g, '')}'s bookmarks are on their way to Input/X. You can go back to Kore.</p>`,
      )
    } catch (cause) {
      const message = cause instanceof XError ? cause.message : 'X sign-in failed.'
      return consentPage(`<h1>X sign-in failed.</h1><p class="muted">${escapeHtml(message)}</p>`)
    }
  }
  if (url.pathname === '/x/connect' && request.method === 'POST') {
    const body = (await request.json().catch(() => ({}))) as Record<string, unknown>
    const clientId = typeof body.clientId === 'string' ? body.clientId.trim() : ''
    if (clientId === '') {
      return Response.json({ error: 'clientId is required' }, { status: 400 })
    }
    const secret = typeof body.clientSecret === 'string' ? body.clientSecret.trim() : ''
    const timeZone =
      typeof body.timeZone === 'string' && body.timeZone !== '' ? body.timeZone : 'UTC'
    return Response.json(
      await startConnect(env, url.origin, {
        clientId,
        clientSecret: secret === '' ? null : secret,
        timeZone,
      }),
    )
  }
  if (url.pathname === '/x/connect' && request.method === 'DELETE') {
    await disconnect(env.DB)
    return new Response(null, { status: 204 })
  }
  if (url.pathname === '/x/settings' && request.method === 'PUT') {
    return await handleSettingsPut(request, env.DB, store, X_SPEC, () => xStatus(env.DB))
  }
  if (url.pathname === '/x/apply' && request.method === 'POST') {
    return await handleApplyPost(env.DB, store, X_SPEC, () => xStatus(env.DB))
  }
  if (url.pathname === '/x/status' && request.method === 'GET') {
    return Response.json(await xStatus(env.DB))
  }
  if (url.pathname === '/x/sync' && request.method === 'POST') {
    await sync()
    return Response.json(await xStatus(env.DB))
  }
  return Response.json({ error: 'not found' }, { status: 404 })
}
