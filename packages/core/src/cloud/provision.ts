import type { Cloudflare } from './cloudflare'
import { FILES_BUCKET } from './file-rules'

/**
 * Create (or find again) everything Kore Cloud needs in the user's own
 * Cloudflare account, then upload the Worker. Every step looks for what an
 * earlier run created first, so running setup again updates the Worker in
 * place and keeps the notes, the agents' grants and the owner key.
 */

export const DATABASE_NAME = 'kore'
export const OAUTH_NAMESPACE = 'kore-oauth'
export const PAGES_NAMESPACE = 'kore-pages'
export const DEFAULT_WORKER_NAME = 'kore-cloud'
export const COMPATIBILITY_DATE = '2026-10-01'
export const COMPATIBILITY_FLAGS = ['nodejs_compat', 'global_fetch_strictly_public'] as const

export interface ProvisionOptions {
  /** The account to use; required only when the token reaches several. */
  accountId?: string | undefined
  workerName?: string | undefined
  /** The bundled Worker module (`worker.js`). */
  bundle: string
  /** `VaultLayout` JSON for `KORE_VAULT_LAYOUT`. */
  layout: string
  /** The owner key: installed on a new Worker, and on an existing one when `replaceKey`. */
  ownerKey: string
  /** False keeps the key already on an existing Worker. */
  replaceKey: boolean
  /** Progress lines for the person running setup. */
  log?: (line: string) => void
}

export interface Provisioned {
  accountId: string
  workerName: string
  url: string
  databaseId: string
  /** True when the Worker did not exist before this run. */
  created: boolean
  /**
   * True when attachments sync: the R2 bucket exists and is bound. False
   * while R2 is not turned on in the account, or the token lacks R2 access;
   * notes sync either way.
   */
  files: boolean
}

interface Account {
  id: string
  name: string
}

/** The one account the token reaches, or the one asked for. */
export async function pickAccount(cf: Cloudflare, accountId?: string): Promise<Account> {
  const accounts = await cf.call<Account[]>('GET', '/accounts?per_page=50')
  if (accountId !== undefined) {
    const chosen = accounts.find((account) => account.id === accountId)
    if (chosen === undefined) {
      throw new Error(`The token cannot reach account ${accountId}.`)
    }
    return chosen
  }
  const [only, ...others] = accounts
  if (only === undefined) {
    throw new Error(
      'The token reaches no Cloudflare account. Create it from the account you want to use.',
    )
  }
  if (others.length > 0) {
    throw new Error(
      `The token reaches ${accounts.length} accounts (${accounts.map((account) => `${account.name}: ${account.id}`).join(', ')}). Pass --account <id>.`,
    )
  }
  return only
}

async function ensureDatabase(cf: Cloudflare, account: string): Promise<string> {
  const found = await cf.call<{ uuid: string; name: string }[]>(
    'GET',
    `/accounts/${account}/d1/database?name=${DATABASE_NAME}`,
  )
  const existing = found.find((database) => database.name === DATABASE_NAME)
  if (existing !== undefined) {
    return existing.uuid
  }
  const created = await cf.call<{ uuid: string }>('POST', `/accounts/${account}/d1/database`, {
    name: DATABASE_NAME,
  })
  return created.uuid
}

async function ensureNamespace(cf: Cloudflare, account: string, title: string): Promise<string> {
  const found = await cf.call<{ id: string; title: string }[]>(
    'GET',
    `/accounts/${account}/storage/kv/namespaces?per_page=100`,
  )
  const existing = found.find((namespace) => namespace.title === title)
  if (existing !== undefined) {
    return existing.id
  }
  const created = await cf.call<{ id: string }>(
    'POST',
    `/accounts/${account}/storage/kv/namespaces`,
    {
      title,
    },
  )
  return created.id
}

/**
 * The attachments bucket, created on first run, or null when the account
 * cannot have one yet: R2 must be turned on once in the Cloudflare
 * dashboard (a checkout, free up to 10 GB), and tokens made before Kore
 * asked for R2 lack the permission. Notes sync without it.
 */
export async function ensureBucket(cf: Cloudflare, account: string): Promise<string | null> {
  try {
    const found = await cf.call<{ buckets: { name: string }[] }>(
      'GET',
      `/accounts/${account}/r2/buckets?name_contains=${FILES_BUCKET}`,
    )
    if (found.buckets.some((bucket) => bucket.name === FILES_BUCKET)) {
      return FILES_BUCKET
    }
    await cf.call('POST', `/accounts/${account}/r2/buckets`, { name: FILES_BUCKET })
    return FILES_BUCKET
  } catch {
    return null
  }
}

/**
 * The Durable Object migration that creates the live channel (`VaultLive` in
 * `apps/cloud/src/live.ts`). Cloudflare applies a migration once per tag, so
 * an upload sends it only to a Worker that has not run it yet.
 */
export const LIVE_MIGRATION_TAG = 'live-v1'

/** The deployed Worker's migration tag (null before any), or undefined when there is no Worker. */
async function deployedWorker(
  cf: Cloudflare,
  account: string,
  name: string,
): Promise<{ migrationTag: string | null } | undefined> {
  const scripts = await cf.call<{ id: string; migration_tag?: string | null }[]>(
    'GET',
    `/accounts/${account}/workers/scripts`,
  )
  const script = scripts.find((candidate) => candidate.id === name)
  return script === undefined ? undefined : { migrationTag: script.migration_tag ?? null }
}

/** The account's `*.workers.dev` subdomain, registering one on a fresh account. */
async function ensureSubdomain(cf: Cloudflare, account: string, fallback: string): Promise<string> {
  try {
    const { subdomain } = await cf.call<{ subdomain: string }>(
      'GET',
      `/accounts/${account}/workers/subdomain`,
    )
    if (subdomain !== '') {
      return subdomain
    }
  } catch {
    // A fresh account has no subdomain yet: register one below.
  }
  const { subdomain } = await cf.call<{ subdomain: string }>(
    'PUT',
    `/accounts/${account}/workers/subdomain`,
    {
      subdomain: fallback,
    },
  )
  return subdomain
}

/**
 * The multipart body of a module Worker upload. A new binding, migration,
 * compatibility date or cron here needs a major bump of WORKER_VERSION (see
 * worker-version.ts).
 */
export function workerUpload(options: {
  bundle: string
  databaseId: string
  oauthNamespace: string
  pagesNamespace: string
  layout: string
  ownerKey: string | null
  /** The attachments bucket to bind as `FILES`, or null to run without files. */
  filesBucket?: string | null
  /** True when the Worker has not run {@link LIVE_MIGRATION_TAG} yet. */
  createLive: boolean
}): FormData {
  const bindings: Record<string, string>[] = [
    { type: 'd1', name: 'DB', id: options.databaseId },
    { type: 'kv_namespace', name: 'OAUTH_KV', namespace_id: options.oauthNamespace },
    { type: 'kv_namespace', name: 'PAGES', namespace_id: options.pagesNamespace },
    { type: 'plain_text', name: 'KORE_VAULT_LAYOUT', text: options.layout },
    { type: 'durable_object_namespace', name: 'LIVE', class_name: 'VaultLive' },
  ]
  if (options.filesBucket !== undefined && options.filesBucket !== null) {
    bindings.push({ type: 'r2_bucket', name: 'FILES', bucket_name: options.filesBucket })
  }
  if (options.ownerKey !== null) {
    bindings.push({ type: 'secret_text', name: 'KORE_OWNER_KEY', text: options.ownerKey })
  }
  const metadata = {
    main_module: 'worker.js',
    compatibility_date: COMPATIBILITY_DATE,
    compatibility_flags: COMPATIBILITY_FLAGS,
    bindings,
    ...(options.createLive
      ? { migrations: { new_tag: LIVE_MIGRATION_TAG, new_sqlite_classes: ['VaultLive'] } }
      : {}),
    // Without a new key, the secret already on the Worker stays as it is.
    ...(options.ownerKey === null ? { keep_bindings: ['secret_text'] } : {}),
  }
  const form = new FormData()
  form.append('metadata', new Blob([JSON.stringify(metadata)], { type: 'application/json' }))
  form.append(
    'worker.js',
    new Blob([options.bundle], { type: 'application/javascript+module' }),
    'worker.js',
  )
  return form
}

/**
 * The Worker's cron: every 15 minutes, the X bookmark sync (it does nothing
 * until X is connected). Set on every deploy, so an older Worker gains it.
 */
export const WORKER_SCHEDULES = [{ cron: '*/15 * * * *' }]

export async function provision(cf: Cloudflare, options: ProvisionOptions): Promise<Provisioned> {
  const log = options.log ?? (() => {})
  const workerName = options.workerName ?? DEFAULT_WORKER_NAME
  const account = await pickAccount(cf, options.accountId)
  log(`Cloudflare account: ${account.name}`)
  const databaseId = await ensureDatabase(cf, account.id)
  log('Database ready')
  const oauthNamespace = await ensureNamespace(cf, account.id, OAUTH_NAMESPACE)
  const pagesNamespace = await ensureNamespace(cf, account.id, PAGES_NAMESPACE)
  log('Storage ready')
  const filesBucket = await ensureBucket(cf, account.id)
  log(filesBucket === null ? 'Files storage off (R2 not available yet)' : 'Files storage ready')
  const deployed = await deployedWorker(cf, account.id, workerName)
  const created = deployed === undefined
  await cf.call(
    'PUT',
    `/accounts/${account.id}/workers/scripts/${workerName}`,
    workerUpload({
      bundle: options.bundle,
      databaseId,
      oauthNamespace,
      pagesNamespace,
      layout: options.layout,
      ownerKey: created || options.replaceKey ? options.ownerKey : null,
      filesBucket,
      createLive: deployed?.migrationTag !== LIVE_MIGRATION_TAG,
    }),
  )
  log(created ? 'Worker uploaded' : 'Worker updated')
  await cf.call(
    'PUT',
    `/accounts/${account.id}/workers/scripts/${workerName}/schedules`,
    WORKER_SCHEDULES,
  )
  const subdomain = await ensureSubdomain(cf, account.id, `kore-${account.id.slice(0, 8)}`)
  await cf.call('POST', `/accounts/${account.id}/workers/scripts/${workerName}/subdomain`, {
    enabled: true,
    previews_enabled: false,
  })
  return {
    accountId: account.id,
    workerName,
    url: `https://${workerName}.${subdomain}.workers.dev`,
    databaseId,
    created,
    files: filesBucket !== null,
  }
}
