import { z } from 'zod'
import { escapeHtml, htmlPage } from './page'
import type { NoteStore } from './store'
import { finishConnect, startConnect, XError, type XEnv } from './x-account'

const connectSchema = z.object({
  clientId: z.string().trim().catch(''),
  clientSecret: z.string().trim().nullable().catch(null),
  timeZone: z.string().catch(''),
})

/**
 * The routes only X has, its sign-in: `POST /x/connect` with
 * `{ clientId, clientSecret?, timeZone }` answers X's sign-in URL, and X sends
 * the browser back to `GET /x/callback`, checked by its state, which keeps the
 * tokens. `null` for any other route.
 */
export async function handleXSignIn(
  request: Request,
  env: XEnv,
  store: NoteStore,
  startSync: () => void,
): Promise<Response | null> {
  const url = new URL(request.url)
  if (url.pathname === '/x/callback' && request.method === 'GET') {
    const code = url.searchParams.get('code')
    const state = url.searchParams.get('state')
    if (code === null || state === null) {
      return htmlPage('<h1>X sign-in cancelled.</h1><p class="muted">Start it again from Kore.</p>')
    }
    try {
      const account = await finishConnect(env, store, url.origin, code, state)
      startSync()
      return htmlPage(
        `<h1>X connected.</h1><p class="muted">@${account.username.replaceAll(/\W/g, '')}'s bookmarks are on their way to Input/X. You can go back to Kore.</p>`,
      )
    } catch (cause) {
      const message = cause instanceof XError ? cause.message : 'X sign-in failed.'
      return htmlPage(`<h1>X sign-in failed.</h1><p class="muted">${escapeHtml(message)}</p>`)
    }
  }
  if (url.pathname === '/x/connect' && request.method === 'POST') {
    const body = connectSchema.safeParse(await request.json().catch(() => null)).data
    if (body === undefined || body.clientId === '') {
      return Response.json({ error: 'clientId is required' }, { status: 400 })
    }
    return Response.json(
      await startConnect(env, url.origin, {
        clientId: body.clientId,
        clientSecret: body.clientSecret || null,
        timeZone: body.timeZone || 'UTC',
      }),
    )
  }
  return null
}
