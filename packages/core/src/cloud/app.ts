import { z } from 'zod'
import { listFiles, readNote } from '../graph/commands'
import { getVaultLayout } from '../graph/vault-layout'
import { deleteSecret, getJsonSecret, setJsonSecret } from '../secrets/keychain'
import { activateKoreCloud, updateKoreCloudWorker, type Activated } from './activate'
import { KoreCloud, type DeviceKind } from './client'
import { Cloudflare, accountPlan, type Fetch } from './cloudflare'
import { isNotePath } from './note-rules'
import { ensureBucket } from './provision'
import type { PairingInvite } from './pairing'
import type { LocalNote } from './upload'
import { WORKER_VERSION, isOlderVersion } from './worker-version'

/**
 * The app's side of Kore Cloud (Plan 34): Settings → Agents turns it on for
 * the open vault. The Worker's URL and the owner key are kept together in
 * the OS keychain (the key is a secret, and the URL means nothing without
 * it), with the vault they belong to, so another vault opened later is told
 * Kore Cloud serves a different one. A phone that joined with a pairing code
 * keeps its own device key the same way, in its own entry.
 */

/** Keychain entry holding {@link StoredKoreCloud} as JSON. */
export const KORE_CLOUD_SECRET = 'kore-cloud'
/** Keychain entry holding a paired device's {@link KoreCloudAccess}. */
export const KORE_CLOUD_DEVICE_SECRET = 'kore-cloud-device'

const storedSchema = z.object({
  url: z.string().url(),
  ownerKey: z.string().min(1),
  accountId: z.string(),
  workerName: z.string(),
  /** The vault root this Kore Cloud serves. */
  vaultRoot: z.string(),
  /**
   * The Cloudflare token Kore Cloud was turned on with, kept so a newer
   * Worker shipped with the app can be installed without asking again.
   * Absent for setups made before it was kept.
   */
  token: z.string().optional(),
})

export type StoredKoreCloud = z.infer<typeof storedSchema>

const deviceSchema = z.object({
  url: z.string().url(),
  key: z.string().min(1),
  deviceId: z.string(),
  vaultRoot: z.string(),
})

/**
 * What sync needs to reach Kore Cloud from this app: the owner's setup on the
 * Mac that made it, or a paired device's own key.
 */
export interface KoreCloudAccess {
  url: string
  key: string
  vaultRoot: string
  /** `owner` set Kore Cloud up and holds the owner key; `device` joined with a code. */
  role: 'owner' | 'device'
  /** A paired device's id in Kore Cloud's device list; null for the owner. */
  deviceId: string | null
}

/**
 * iOS moves an app's sandbox to a new `Application/<UUID>/` folder on
 * updates and restores, so a vault in the sandbox's Documents changes its
 * absolute path while staying the same vault. The UUID (and the `/private`
 * alias of `/var`) is ignored when telling vaults apart.
 */
const IOS_APP_CONTAINER = /^\/var\/mobile\/Containers\/Data\/Application\/[0-9A-Fa-f-]+\//

/** A vault root with the parts iOS changes on update left out. */
export function vaultRootKey(root: string): string {
  return root
    .replace(/^\/private\/var\//, '/var/')
    .replace(IOS_APP_CONTAINER, '/var/mobile/Containers/Data/Application/*/')
}

/** Whether two roots are the same vault, across iOS sandbox moves. */
export function sameVaultRoot(a: string, b: string): boolean {
  return vaultRootKey(a) === vaultRootKey(b)
}

/**
 * Whether a vault root lives in iCloud Drive: the app's container and the
 * user-visible iCloud Drive folder both sit under `…/Library/Mobile
 * Documents/` on macOS and iOS.
 */
export function isICloudRoot(root: string): boolean {
  return root.includes('/Mobile Documents/')
}

/**
 * Whether Kore Cloud may sync a phone's vault at `root`. On an iPhone it
 * keeps its vault on the iPhone, never in iCloud Drive (Mario, 2026-12-13):
 * iOS takes notes it thinks you won't open off the phone, a sync that finds
 * a note missing takes it for a deletion, and two syncs writing one folder
 * fight over it. Between 9 and 11 December that took 486 notes out of a
 * vault. Kore Cloud already carries every note to every device.
 */
export function koreCloudCanSyncPhoneVault(root: string): boolean {
  return !isICloudRoot(root)
}

/**
 * Point this device's Kore Cloud at `vaultRoot` (the phone's own vault when
 * it leaves iCloud Drive). The next start syncs it from scratch: its sync
 * state is kept per vault, so nothing remembered about the old folder can
 * read as a deletion in the new one.
 */
export async function moveKoreCloudToVault(vaultRoot: string): Promise<void> {
  const access = await loadKoreCloudAccess()
  if (access !== null) {
    await moveStoredVaultRoot(access.role, vaultRoot)
  }
}

/** The Kore Cloud this app turned on, or null. */
export async function loadKoreCloud(): Promise<StoredKoreCloud | null> {
  return await getJsonSecret(KORE_CLOUD_SECRET, storedSchema)
}

/** How this app reaches Kore Cloud for sync, or null when it does not. */
export async function loadKoreCloudAccess(): Promise<KoreCloudAccess | null> {
  const owner = await loadKoreCloud()
  if (owner !== null) {
    return {
      url: owner.url,
      key: owner.ownerKey,
      vaultRoot: owner.vaultRoot,
      role: 'owner',
      deviceId: null,
    }
  }
  const device = await getJsonSecret(KORE_CLOUD_DEVICE_SECRET, deviceSchema)
  return device === null
    ? null
    : {
        url: device.url,
        key: device.key,
        vaultRoot: device.vaultRoot,
        role: 'device',
        deviceId: device.deviceId,
      }
}

/**
 * This app's Kore Cloud access when it serves `vaultRoot`, or null. When iOS
 * moved the vault (see {@link sameVaultRoot}), the stored root is brought up
 * to date so sync carries on where it was.
 */
export async function loadKoreCloudAccessForVault(
  vaultRoot: string,
): Promise<KoreCloudAccess | null> {
  const access = await loadKoreCloudAccess()
  if (access === null || !sameVaultRoot(access.vaultRoot, vaultRoot)) {
    return null
  }
  if (access.vaultRoot !== vaultRoot) {
    await moveStoredVaultRoot(access.role, vaultRoot)
  }
  return { ...access, vaultRoot }
}

async function moveStoredVaultRoot(
  role: KoreCloudAccess['role'],
  vaultRoot: string,
): Promise<void> {
  if (role === 'owner') {
    const owner = await loadKoreCloud()
    if (owner !== null) {
      await setJsonSecret(KORE_CLOUD_SECRET, { ...owner, vaultRoot } satisfies StoredKoreCloud)
    }
    return
  }
  const device = await getJsonSecret(KORE_CLOUD_DEVICE_SECRET, deviceSchema)
  if (device !== null) {
    await setJsonSecret(KORE_CLOUD_DEVICE_SECRET, {
      ...device,
      vaultRoot,
    } satisfies z.infer<typeof deviceSchema>)
  }
}

/**
 * Join the Kore Cloud in `invite` with this device and the open vault: the
 * code becomes this device's own key, kept in the keychain.
 */
export async function pairKoreCloud(options: {
  invite: PairingInvite
  name: string
  kind: DeviceKind
  vaultRoot: string
  fetch: Fetch
}): Promise<KoreCloudAccess> {
  const { device, key } = await KoreCloud.claim(
    options.invite.url,
    { code: options.invite.code, name: options.name, kind: options.kind },
    options.fetch,
  )
  const stored = {
    url: options.invite.url,
    key,
    deviceId: device.id,
    vaultRoot: options.vaultRoot,
  }
  await setJsonSecret(KORE_CLOUD_DEVICE_SECRET, stored satisfies z.infer<typeof deviceSchema>)
  return {
    url: stored.url,
    key,
    vaultRoot: stored.vaultRoot,
    role: 'device',
    deviceId: device.id,
  }
}

/**
 * Forget Kore Cloud on this device, as owner and as a paired device. The
 * Worker and its notes stay in Cloudflare.
 */
export async function forgetKoreCloud(): Promise<void> {
  await deleteSecret(KORE_CLOUD_SECRET)
  await deleteSecret(KORE_CLOUD_DEVICE_SECRET)
}

/** Every note of the open vault that may go to Kore Cloud, read from disk. */
async function readVaultNotes(generation: number): Promise<LocalNote[]> {
  const files = (await listFiles(generation)).filter(
    (file) => file.placeholder !== true && isNotePath(file.path),
  )
  const notes: LocalNote[] = []
  for (const file of files) {
    notes.push({ path: file.path, source: await readNote(file.path, generation) })
  }
  return notes
}

export interface ActivateForVaultOptions {
  token: string
  fetch: Fetch
  /** The bundled Worker module (the app loads it on demand). */
  bundle: string
  vaultRoot: string
  generation: number
  onStep?: (line: string) => void
  onUpload?: (sent: number, total: number) => void
}

/**
 * Turn Kore Cloud on for the open vault, or update it in place when this app
 * already turned it on for the same vault (same Worker, same owner key).
 */
export async function activateKoreCloudForVault(
  options: ActivateForVaultOptions,
): Promise<Activated> {
  const stored = await loadKoreCloud()
  const saved =
    stored !== null && sameVaultRoot(stored.vaultRoot, options.vaultRoot) ? stored : null
  return await activateKoreCloud({
    token: options.token,
    fetch: options.fetch,
    bundle: options.bundle,
    layout: getVaultLayout(),
    saved,
    readNotes: () => readVaultNotes(options.generation),
    onConfig: async (config) => {
      await setJsonSecret(KORE_CLOUD_SECRET, {
        ...config,
        vaultRoot: options.vaultRoot,
        token: options.token.trim(),
      } satisfies StoredKoreCloud)
    },
    ...(options.onStep === undefined ? {} : { onStep: options.onStep }),
    ...(options.onUpload === undefined ? {} : { onUpload: options.onUpload }),
  })
}

/**
 * Where the Worker in the user's Cloudflare account stands against the one
 * this app ships: `current` (or nothing to compare), `updated` just now,
 * `needs-token` when it is older and no token was kept (a setup made before
 * tokens were kept, or one Cloudflare stopped accepting), `unreachable`
 * while it does not answer.
 */
export type WorkerRefresh = 'current' | 'updated' | 'needs-token' | 'unreachable'

/**
 * On the Mac that set Kore Cloud up: install the app's newer Worker when the
 * running one is older, with the token kept at activation. A current Worker
 * running without attachments is installed again once R2 becomes available
 * (turned on in the account, token given R2 access), which binds the
 * bucket. The bundle is loaded only when an update is due (a large module).
 */
export async function refreshKoreCloudWorker(options: {
  fetch: Fetch
  loadBundle: () => Promise<string>
  pollMs?: number
}): Promise<WorkerRefresh> {
  const stored = await loadKoreCloud()
  if (stored === null) {
    return 'current'
  }
  const info = await koreCloudClient(stored, options.fetch).info()
  if (info === null) {
    return 'unreachable'
  }
  const older = isOlderVersion(info.version, WORKER_VERSION)
  const filesOff = info.files === false
  if (!older && !filesOff) {
    return 'current'
  }
  if (stored.token === undefined || stored.token === '') {
    return older ? 'needs-token' : 'current'
  }
  if (!older) {
    const cf = new Cloudflare(stored.token, options.fetch)
    if ((await ensureBucket(cf, stored.accountId)) === null) {
      return 'current'
    }
  }
  try {
    await updateKoreCloudWorker({
      token: stored.token,
      fetch: options.fetch,
      bundle: await options.loadBundle(),
      layout: getVaultLayout(),
      config: stored,
      ...(options.pollMs === undefined ? {} : { pollMs: options.pollMs }),
    })
  } catch (cause) {
    console.error('Kore Cloud update failed:', cause)
    return 'needs-token'
  }
  return 'updated'
}

/**
 * On the Mac that set Kore Cloud up: read the account's Workers plan from
 * Cloudflare with the kept token and tell the Worker, so the space meter's
 * cap (500 MB free, 10 GB paid) follows an upgrade on every device. Does
 * nothing without a kept token or when Cloudflare does not say.
 */
export async function refreshKoreCloudPlan(options: { fetch: Fetch }): Promise<void> {
  const stored = await loadKoreCloud()
  if (stored?.token === undefined || stored.token === '') {
    return
  }
  const plan = await accountPlan(new Cloudflare(stored.token, options.fetch), stored.accountId)
  if (plan !== null) {
    await koreCloudClient(stored, options.fetch).setPlan(plan)
  }
}

/** The saved Kore Cloud as a client: agents, revoking one, pairing, sync. */
export function koreCloudClient(stored: StoredKoreCloud, fetchFn: Fetch): KoreCloud {
  return new KoreCloud(stored.url, stored.ownerKey, fetchFn)
}
