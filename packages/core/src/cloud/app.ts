import { z } from 'zod'
import { listFiles, readNote } from '../graph/commands'
import { getVaultLayout } from '../graph/vault-layout'
import { deleteSecret, getJsonSecret, setJsonSecret } from '../secrets/keychain'
import { activateKoreCloud, type Activated } from './activate'
import { KoreCloud, type DeviceKind } from './client'
import type { Fetch } from './cloudflare'
import { isNotePath } from './note-rules'
import type { PairingInvite } from './pairing'
import type { LocalNote } from './upload'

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
  const saved = stored !== null && stored.vaultRoot === options.vaultRoot ? stored : null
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
      } satisfies StoredKoreCloud)
    },
    ...(options.onStep === undefined ? {} : { onStep: options.onStep }),
    ...(options.onUpload === undefined ? {} : { onUpload: options.onUpload }),
  })
}

/** The saved Kore Cloud as a client: agents, revoking one, pairing, sync. */
export function koreCloudClient(stored: StoredKoreCloud, fetchFn: Fetch): KoreCloud {
  return new KoreCloud(stored.url, stored.ownerKey, fetchFn)
}
