import { errorMessage, KoreError } from '@kore/core/errors'
import { z } from 'zod'
import { startApply } from './connector-apply'
import {
  applyNow,
  askForAll,
  connectorStatus,
  forgetAccount,
  readAccount,
  saveConnection,
  syncConnector,
  type CloudConnector,
  type ConnectorAccount,
} from './connector-run'
import {
  applyConnectorSettingsPatch,
  ensureConnectorType,
  readConnectorSettings,
  saveConnectorSettings,
} from './connector-settings'
import type { NoteStore } from './store'

/** What the routes work with, given by the Worker. */
interface ConnectorContext {
  readonly db: D1Database
  readonly store: NoteStore
  /** Keep the Worker alive until this is done. */
  waitUntil(work: Promise<unknown>): void
}

const settingsSchema = z.record(z.string(), z.unknown())

const connectSchema = z.object({
  token: z.string().trim().catch(''),
  timeZone: z.string().trim().catch(''),
  settings: settingsSchema.nullable().catch(null),
})

/** A zone the runtime knows, else UTC. */
function knownZone(zone: string): string {
  try {
    new Intl.DateTimeFormat('en', { timeZone: zone })
    return zone
  } catch {
    return 'UTC'
  }
}

function refused(reason: string): Response {
  return Response.json({ error: reason }, { status: 400 })
}

/**
 * `POST /<source>/connect` with `{ token, timeZone?, settings? }`: check the
 * key, save `settings` (the app's folder, pattern, tags…) and keep the key,
 * in that order, so a run that sees the account sees the settings. The first
 * import starts in the background.
 */
async function connect<Account extends ConnectorAccount>(
  request: Request,
  connector: CloudConnector<Account>,
  { db, store }: ConnectorContext,
  startSync: () => void,
): Promise<Response | null> {
  const { spec } = connector
  const body = connectSchema.safeParse(await request.json().catch(() => null)).data
  if (body === undefined || body.token === '') {
    return refused('token is required')
  }
  const { token, settings } = body
  try {
    const current = await readConnectorSettings(db, spec)
    if (settings !== null) {
      // A bad value connects nothing.
      applyConnectorSettingsPatch(spec, current, settings)
    }
    const previous = await readAccount(db, connector)
    const credential = { token, timeZone: knownZone(body.timeZone) }
    const account = await connector.connect?.(credential, previous)
    if (account === undefined) {
      return null
    }
    if (settings !== null) {
      await saveConnectorSettings(db, store, spec, settings)
    }
    await saveConnection(db, spec, account)
  } catch (cause) {
    return refused(errorMessage(cause))
  }
  await ensureConnectorType(store, spec, await readConnectorSettings(db, spec))
  startSync()
  return Response.json(await connectorStatus(db, connector))
}

/** `PUT /<source>/settings`: save any subset of the settings; 400 with the reason on a bad value. */
async function changeSettings<Account extends ConnectorAccount>(
  request: Request,
  connector: CloudConnector<Account>,
  { db, store }: ConnectorContext,
): Promise<Response> {
  const patch = settingsSchema.safeParse(await request.json().catch(() => null))
  if (!patch.success) {
    return refused('a settings object is required')
  }
  try {
    await saveConnectorSettings(db, store, connector.spec, patch.data)
  } catch (cause) {
    if (cause instanceof KoreError && cause.kind === 'parse') {
      return refused(cause.message)
    }
    throw cause
  }
  return Response.json(await connectorStatus(db, connector))
}

/**
 * `/<source>/*` for the owner and paired devices (the Worker checks the key
 * first): connect and disconnect (the notes stay), `settings`, `apply`,
 * `status` and `sync`. All but the disconnect answer the status. The apps
 * call `apply` again while `applying` stays set; the cron finishes it
 * otherwise.
 */
export async function handleConnector<Account extends ConnectorAccount>(
  request: Request,
  connector: CloudConnector<Account>,
  context: ConnectorContext,
): Promise<Response> {
  const { db, store } = context
  const { spec } = connector
  const startSync = (): void => {
    context.waitUntil(
      syncConnector(connector, db, store).catch((cause: unknown) =>
        console.warn(`${spec.connector.label}:`, cause),
      ),
    )
  }
  const own = await connector.route?.(request, store, startSync)
  if (own != null) {
    return own
  }
  const { pathname } = new URL(request.url)
  switch (`${request.method} ${pathname.slice(spec.id.length + 2)}`) {
    case 'POST connect': {
      const answer = await connect(request, connector, context, startSync)
      if (answer !== null) {
        return answer
      }
      break
    }
    case 'DELETE connect':
      await forgetAccount(db, spec)
      return new Response(null, { status: 204 })
    case 'PUT settings':
      return await changeSettings(request, connector, context)
    case 'POST apply':
      await startApply(db, spec)
      await applyNow(db, store, spec)
      return Response.json(await connectorStatus(db, connector))
    case 'POST sync':
      await askForAll(db, spec)
      await syncConnector(connector, db, store)
      return Response.json(await connectorStatus(db, connector))
    case 'GET status':
      return Response.json(await connectorStatus(db, connector))
  }
  return Response.json({ error: 'not found' }, { status: 404 })
}
