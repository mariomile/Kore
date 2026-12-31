import { HttpStatusError } from '@kore/core/connectors/http'
import { errorMessage, KoreError } from '@kore/core/errors'
import { applyStatus, runApply } from './connector-apply'
import { freePaths, isOutage, originOf, pathsFor, rememberNote } from './connector-notes'
import {
  connectorOffers,
  inFolder,
  readConnectorSettings,
  type CloudConnectorSpec,
  type ConnectorSettings,
} from './connector-settings'
import { isAllowanceSpent } from './d1-errors'
import { placeDailyLines } from './daily-lines'
import { deleteSetting, readSetting, saveSetting, withLease } from './settings-row'
import type { NoteStore, StoredNote } from './store'

/**
 * The run every source Kore Cloud syncs shares: under the source's lease it
 * goes on with "Apply" (`./connector-apply`), tries again the items that
 * gave no note, has the source bring in what is new, links the new notes in
 * the daily note, and keeps how it went for `/<source>/status`. A source
 * ({@link CloudConnector}) says only what differs: what it reads and where
 * it stopped, and the fields of its own in the status.
 */

/** An item that could not get its note. */
interface FailedItem {
  readonly id: string
  readonly error: string
  /** When it first failed. */
  readonly at: string
  /** When a run tries it again. */
  readonly retryAt: string
}

/** What is kept of a connection between runs; each source adds its credentials and how far it has read. */
export interface ConnectorAccount {
  /** Names this connection: a run started on an earlier one never saves over it. `null`: kept by a Worker before 0.28.0. */
  connection: string | null
  /** IANA zone the notes' and the daily notes' days are in. */
  timeZone: string
  /** Notes written so far. */
  created: number
  /** New notes waiting for their daily note. */
  pendingDaily: { readonly date: string }[]
  /** Items passed over so that the others could go on. */
  failed: FailedItem[]
  /** The item at which a database error stopped the last run. */
  stoppedAt?: string | undefined
  lastRunAt: string | null
  lastError: string | null
}

/** What every source keeps of an account nothing was done with yet. */
export function newAccount(): ConnectorAccount {
  return {
    connection: null,
    timeZone: 'UTC',
    created: 0,
    pendingDaily: [],
    failed: [],
    lastRunAt: null,
    lastError: null,
  }
}

/** What a run works with. */
export interface Run<Account extends ConnectorAccount> {
  readonly db: D1Database
  readonly store: NoteStore
  readonly spec: CloudConnectorSpec
  readonly account: Account
  readonly settings: ConnectorSettings
  readonly now: Date
  /** When the owner last pressed "Sync now". */
  readonly askedAt: string | null
}

/** What `POST /<source>/connect` brings for a source that takes a key. */
interface TokenCredential {
  readonly token: string
  readonly timeZone: string
}

/** One source, as the shared run and routes (`./connector-routes`) see it. */
export interface CloudConnector<Account extends ConnectorAccount = ConnectorAccount> {
  readonly spec: CloudConnectorSpec
  /** The account as this Worker keeps it, from one an earlier Worker saved. */
  upgrade(stored: Account): Account
  /** The status fields only this source has. */
  status(account: Account, settings: ConnectorSettings): Record<string, unknown>
  /** Bring in what is new, going on from where the last run stopped; each item through {@link tryItem}. */
  read(run: Run<Account>): Promise<void>
  /** Try the items `ids` again, forgetting those the source no longer has ({@link forgetFailed}). */
  retry(run: Run<Account>, ids: readonly string[]): Promise<void>
  /** The daily-note line for an entry of `pendingDaily`; `null` when its note is gone. */
  dailyLine?(run: Run<Account>, entry: Account['pendingDaily'][number]): Promise<string | null>
  /** Check the credential and answer the account to keep, which goes on from `previous` where it can. */
  connect?(credential: TokenCredential, previous: Account | null): Promise<Account>
  /** Answer a route only this source has (`null`: it isn't one); `startSync` starts a run in the background. */
  route?(request: Request, store: NoteStore, startSync: () => void): Promise<Response | null>
}

/** Failed items one run tries again. */
const RETRIES_PER_RUN = 12
/** The first retry is the next run's; the ones after it are a day apart, since reading an item can cost money. */
const RETRY_EVERY_MS = 24 * 60 * 60 * 1000

function accountKey(spec: CloudConnectorSpec): string {
  return `${spec.id}:account`
}

/** When the owner last pressed "Sync now": a row of its own, so no run's progress overwrites it. */
function askedKey(spec: CloudConnectorSpec): string {
  return `${spec.id}:asked`
}

/** The account connected now, or null. */
export async function readAccount<Account extends ConnectorAccount>(
  db: D1Database,
  connector: Pick<CloudConnector<Account>, 'spec' | 'upgrade'>,
): Promise<Account | null> {
  const stored = await readSetting<Account>(db, accountKey(connector.spec))
  return stored === null ? null : connector.upgrade({ ...newAccount(), ...stored })
}

/** Keep `account` as a new connection, which no run under way writes over. */
export async function saveConnection(
  db: D1Database,
  spec: CloudConnectorSpec,
  account: ConnectorAccount,
): Promise<void> {
  const connection = crypto.randomUUID()
  await saveSetting(db, accountKey(spec), { ...account, connection, lastError: null })
}

/** Forget the account; the notes and the settings stay. */
export async function forgetAccount(db: D1Database, spec: CloudConnectorSpec): Promise<void> {
  await deleteSetting(db, accountKey(spec))
}

/** Keep how far the run has come, unless a disconnect or a new connection came first. */
export async function saveProgress<Account extends ConnectorAccount>({
  db,
  spec,
  account,
}: Run<Account>): Promise<void> {
  await db
    .prepare(
      `UPDATE settings SET value = ?2, updated_at = ?3
       WHERE name = ?1 AND json_extract(value, '$.connection') IS ?4`,
    )
    .bind(accountKey(spec), JSON.stringify(account), new Date().toISOString(), account.connection)
    .run()
}

/** Have the next run try everything it left behind again, whenever that was due. */
export async function askForAll(db: D1Database, spec: CloudConnectorSpec): Promise<void> {
  await saveSetting(db, askedKey(spec), new Date().toISOString())
}

/** What the apps show of the source in Integrations. */
export async function connectorStatus<Account extends ConnectorAccount>(
  db: D1Database,
  connector: CloudConnector<Account>,
): Promise<Record<string, unknown>> {
  const { spec } = connector
  const account = await readAccount(db, connector)
  if (account === null) {
    return { connected: false }
  }
  const settings = await readConnectorSettings(db, spec)
  const [failed] = account.failed
  const others = account.failed.length - 1
  const failure =
    failed === undefined ? null : `${failed.error}${others > 0 ? ` (and ${others} more)` : ''}`
  return {
    connected: true,
    settings,
    offers: connectorOffers(spec),
    ...(await applyStatus(db, spec)),
    ...connector.status(account, settings),
    lastRunAt: account.lastRunAt,
    lastError: account.lastError ?? failure,
  }
}

/** Whether a failure stops the run: the source or the database as a whole, not the one item at hand. */
function stopsRun(cause: unknown): boolean {
  if (cause instanceof KoreError && !(cause instanceof HttpStatusError)) {
    return cause.kind === 'auth' || cause.kind === 'network'
  }
  return isOutage(cause)
}

/** Take item `id` off the failed ones. */
export function forgetFailed({ account }: Run<ConnectorAccount>, id: string): void {
  account.failed = account.failed.filter((item) => item.id !== id)
}

/**
 * Do `work` for item `id`; when it fails, the item (called `name` in the
 * error) is noted for a later run and this one goes on with the others. A
 * database error stops the run, unless it comes again at the same item.
 */
export async function tryItem(
  run: Run<ConnectorAccount>,
  { id, name }: { readonly id: string; readonly name?: string },
  work: () => Promise<void>,
): Promise<void> {
  const before = run.account.failed.find((item) => item.id === id)
  const { stoppedAt } = run.account
  try {
    await work()
    forgetFailed(run, id)
  } catch (cause) {
    const again = before !== undefined || stoppedAt === id
    if (stopsRun(cause) && !(again && isOutage(cause) && !isAllowanceSpent(cause))) {
      run.account.stoppedAt = isOutage(cause) ? id : undefined
      throw cause
    }
    const now = run.now.getTime()
    const message = errorMessage(cause)
    forgetFailed(run, id)
    run.account.failed.push({
      id,
      error: name === undefined ? message : `${name}: ${message}`,
      at: before?.at ?? new Date().toISOString(),
      retryAt: new Date(before === undefined ? now : now + RETRY_EVERY_MS).toISOString(),
    })
  }
}

/** Write a new item's note where the settings put it, under a free name. */
export async function createNote(
  { db, store, spec, settings, account }: Run<ConnectorAccount>,
  item: {
    readonly id: string
    readonly title: string
    readonly fields: Readonly<Record<string, string>>
    readonly source: string
  },
): Promise<void> {
  const { id, title, source } = item
  for (const path of await freePaths(store, pathsFor(spec, settings, id, item.fields))) {
    const outcome = await store.write({ path, source, baseVersion: 0, author: spec.author })
    if (outcome.status === 'ok') {
      const origin = originOf(spec, source, { look: settings, title, path })
      await rememberNote(db, spec, { id, path, origin })
      account.created += 1
      return
    }
  }
  throw new Error(`No free note name in ${settings.folder === '' ? 'the vault' : settings.folder}`)
}

/** Take the note the vault already has for item `id` as its own, under the name it has; one outside the settings' folder stays as the user keeps it. */
export async function recognizeNote(
  { db, spec, settings }: Run<ConnectorAccount>,
  { id, title }: { readonly id: string; readonly title: string },
  { path, source }: Pick<StoredNote, 'path' | 'source'>,
): Promise<void> {
  const look = inFolder(path, settings.folder) ? settings : null
  await rememberNote(db, spec, { id, path, origin: originOf(spec, source, { look, title }) })
}

async function linkNewNotes<Account extends ConnectorAccount>(
  connector: CloudConnector<Account>,
  run: Run<Account>,
): Promise<void> {
  const { account, store, settings, spec } = run
  account.pendingDaily = await placeDailyLines<Account['pendingDaily'][number]>(
    store,
    account.pendingDaily,
    async (entry) => (await connector.dailyLine?.(run, entry)) ?? null,
    settings.daily,
    account.timeZone,
    spec.author,
  )
}

/**
 * One run, unless another is under way. A failure is kept for the status
 * and never holds back the steps after it; the next run goes on from where
 * this one stopped.
 */
export async function syncConnector<Account extends ConnectorAccount>(
  connector: CloudConnector<Account>,
  db: D1Database,
  store: NoteStore,
): Promise<void> {
  const { spec } = connector
  const now = new Date()
  await withLease(db, `${spec.id}:run`, now, async () => {
    const problems: string[] = []
    const step = async (work: () => Promise<void>): Promise<void> => {
      try {
        await work()
      } catch (cause) {
        problems.push(errorMessage(cause))
      }
    }
    await step(async () => {
      const problem = await runApply(db, store, spec)
      if (problem !== null) {
        problems.push(problem)
      }
    })
    const account = await readAccount(db, connector)
    if (account === null) {
      return
    }
    const settings = await readConnectorSettings(db, spec)
    const askedAt = await readSetting<string>(db, askedKey(spec))
    const run: Run<Account> = { db, store, spec, account, settings, now, askedAt }
    const asked = askedAt !== null && askedAt > (account.lastRunAt ?? '')
    const due = account.failed
      .filter(({ retryAt }) => asked || retryAt <= now.toISOString())
      .slice(0, RETRIES_PER_RUN)
    if (due.length > 0) {
      await step(
        async () =>
          await connector.retry(
            run,
            due.map(({ id }) => id),
          ),
      )
    }
    await step(async () => await connector.read(run))
    await step(async () => await linkNewNotes(connector, run))
    // The last problem: what stopped the read tells more than a note "Apply" left.
    account.lastError = problems.at(-1) ?? null
    account.lastRunAt = now.toISOString()
    if (account.lastError !== null) {
      console.warn(`${spec.connector.label}:`, account.lastError)
    }
    await saveProgress(run)
  })
}

/** Go on with "Apply" now, unless a run is under way (it does so itself), and keep what went wrong for the status. */
export async function applyNow(
  db: D1Database,
  store: NoteStore,
  spec: CloudConnectorSpec,
): Promise<void> {
  await withLease(db, `${spec.id}:run`, new Date(), async () => {
    const problem = await runApply(db, store, spec).catch(errorMessage)
    if (problem !== null) {
      await db
        .prepare(`UPDATE settings SET value = json_set(value, '$.lastError', ?2) WHERE name = ?1`)
        .bind(accountKey(spec), problem)
        .run()
    }
  })
}
