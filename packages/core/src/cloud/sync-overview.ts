import type { CloudSyncStatus } from './sync-engine'
import type { SyncStatus } from '../sync/engine'
import type { DeviceKind, KoreCloudDevice } from './client'
import type { SyncFiles, SyncStorage } from './storage-plan'

/**
 * What Settings → Sync shows, whatever carries the vault between devices
 * (Plan 34, slice 4). This is the contract the Sync and Agents pages build
 * against; the app's sync provider implements {@link SyncControls}. Pieces
 * that need the Worker (devices, storage, pairing, connect links) arrive with
 * the iPhone client; until then the provider leaves them `null`.
 */

/** The one system that writes the vault between devices. */
export type SyncPrimary = 'kore-cloud' | 'github' | 'icloud' | 'off'

/** One line of state, the same for every {@link SyncPrimary}. */
export interface SyncOverviewStatus {
  state: 'in-sync' | 'syncing' | 'offline' | 'paused' | 'error'
  /** When this device last agreed with the others, in ms; null before the first sync. */
  lastChangeAt: number | null
  /** Plain words for `offline`, `paused` and `error`. */
  message?: string
  /** Set while `paused`: a mass deletion waiting for the user's yes. */
  pausedDeletion?: {
    direction: 'incoming' | 'outgoing'
    deleted: number
    tracked: number
    /** The notes in question, as vault paths, so the user sees them before saying yes. */
    paths: readonly string[]
  }
  /**
   * Set while `paused` because Kore Cloud is set up for a phone vault in
   * iCloud Drive, which it does not sync (`koreCloudCanSyncPhoneVault`):
   * the way on is moving the notes to the phone's own vault.
   */
  needsPhoneVault?: true
}

/** How a phone whose Kore Cloud vault is in iCloud Drive reads: paused until it moves. */
export const PHONE_VAULT_IN_ICLOUD: SyncOverviewStatus = {
  state: 'paused',
  lastChangeAt: null,
  message:
    'Kore Cloud keeps your notes on this iPhone, not in iCloud Drive. Move them here and Kore Cloud fills the vault again.',
  needsPhoneVault: true,
}

export interface SyncDevice {
  /** Kore Cloud's id for the device; null for the owner's Mac, which has none. */
  id: string | null
  name: string
  kind: DeviceKind
  lastSeenAt: number
  isThisDevice: boolean
}

export type { CloudPlan, SyncFiles, SyncStorage, SyncStorageParts } from './storage-plan'

export interface SyncBackups {
  /** Kore Cloud copying every note to a GitHub repo; null until set up. */
  githubMirror: { repo: string; lastCopiedAt: number | null; enabled: boolean } | null
}

/** What a phone scans to join Kore Cloud: short-lived and single-use. */
export interface PairingCode {
  /** Encoded in the QR code. */
  payload: string
  expiresAt: number
}

/** An agent app's way in: the connector URL plus a one-time code (never the owner key). */
export interface ConnectLink {
  url: string
  code: string
  expiresAt: number
}

export type AgentApp = 'claude' | 'chatgpt' | 'grok' | 'other'

/** Everything Settings → Sync and the agent sheets read and do. */
export interface SyncControls {
  primary: SyncPrimary
  status: SyncOverviewStatus | null
  devices: readonly SyncDevice[] | null
  storage: SyncStorage | null
  /** Attachments in Kore Cloud; null while its file storage is off or unknown. */
  files: SyncFiles | null
  backups: SyncBackups
  setPrimary(primary: SyncPrimary): Promise<void>
  confirmDeletions(): Promise<void>
  startPairing(): Promise<PairingCode>
  /**
   * Take another device off Kore Cloud (its key stops working); null when
   * this app can't (only the owner's Mac removes devices).
   */
  removeDevice: ((id: string) => Promise<void>) | null
  /** Ask Kore Cloud for the device list again (it also refreshes by itself). */
  refreshDevices(): void
  connectLink(app: AgentApp): Promise<ConnectLink>
}

/** Kore Cloud's engine status in the provider-neutral shape. */
export function cloudOverviewStatus(
  status: CloudSyncStatus,
  lastChangeAt: number | null,
): SyncOverviewStatus {
  switch (status.state) {
    case 'idle':
      return { state: 'in-sync', lastChangeAt: status.syncedAt ?? lastChangeAt }
    case 'syncing':
      return { state: 'syncing', lastChangeAt }
    case 'offline':
      return { state: 'offline', lastChangeAt, message: status.message }
    case 'paused':
      return {
        state: 'paused',
        lastChangeAt,
        pausedDeletion: {
          direction: status.direction,
          deleted: status.deleted,
          tracked: status.tracked,
          paths: status.paths,
        },
      }
  }
}

/**
 * Which system writes the vault between devices, from what is set up: Kore
 * Cloud when this vault has it, else GitHub, else iCloud Drive (a vault
 * stored there), else nothing.
 */
export function choosePrimary(setUp: {
  koreCloud: boolean
  github: boolean
  icloud: boolean
}): SyncPrimary {
  if (setUp.koreCloud) {
    return 'kore-cloud'
  }
  if (setUp.github) {
    return 'github'
  }
  return setUp.icloud ? 'icloud' : 'off'
}

/** How each sync method is named wherever Kore shows it. */
export const SYNC_METHOD_NAMES: Record<Exclude<SyncPrimary, 'off'>, string> = {
  'kore-cloud': 'Kore Cloud',
  github: 'GitHub',
  icloud: 'iCloud Drive',
}

const SUMMARY_ATTENTION: Partial<Record<SyncOverviewStatus['state'], string>> = {
  offline: 'Offline',
  paused: 'Paused',
  error: 'Needs a look',
}

/**
 * The one or two words a Settings row shows for sync: what carries the vault
 * ("Kore Cloud"), "Off" only when nothing does, and the state instead of the
 * name when it needs the user (offline, paused, error).
 */
export function syncSummary(primary: SyncPrimary, status: SyncOverviewStatus | null): string {
  if (primary === 'off') {
    return 'Off'
  }
  return (
    (status === null ? undefined : SUMMARY_ATTENTION[status.state]) ?? SYNC_METHOD_NAMES[primary]
  )
}

/** GitHub sync's engine status in the provider-neutral shape. */
export function gitOverviewStatus(status: SyncStatus): SyncOverviewStatus {
  switch (status.state) {
    case 'idle':
      return { state: 'in-sync', lastChangeAt: null }
    case 'syncing':
      return { state: 'syncing', lastChangeAt: null }
    case 'offline':
      return { state: 'offline', lastChangeAt: null, message: status.message }
    case 'error':
      return {
        state: status.errorKind === 'massDeletion' ? 'paused' : 'error',
        lastChangeAt: null,
        message: status.message,
      }
  }
}

/**
 * Kore Cloud's device list for Settings. The owner's Mac holds the owner key
 * rather than a device key, so it is not in the Worker's list: it is added
 * here as this device.
 */
export function overviewDevices(
  devices: readonly KoreCloudDevice[],
  me: { role: 'owner' | 'device'; deviceId: string | null },
  now: number,
): SyncDevice[] {
  const listed = devices.map((device) => ({
    id: device.id,
    name: device.name,
    kind: device.kind,
    lastSeenAt: Date.parse(device.lastSeenAt),
    isThisDevice: me.role === 'device' && device.id === me.deviceId,
  }))
  return me.role === 'owner'
    ? [{ id: null, name: 'This Mac', kind: 'mac', lastSeenAt: now, isThisDevice: true }, ...listed]
    : listed
}
