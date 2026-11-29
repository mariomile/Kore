import type { CloudSyncStatus } from './sync-engine'
import type { DeviceKind } from './client'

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
  pausedDeletion?: { direction: 'incoming' | 'outgoing'; deleted: number; tracked: number }
}

export interface SyncDevice {
  name: string
  kind: DeviceKind
  lastSeenAt: number
  isThisDevice: boolean
}

export interface SyncStorage {
  usedBytes: number
  /** The plan's cap for one database (500 MB on Cloudflare's free plan). */
  limitBytes: number
}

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
  backups: SyncBackups
  setPrimary(primary: SyncPrimary): Promise<void>
  confirmDeletions(): Promise<void>
  startPairing(): Promise<PairingCode>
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
        },
      }
  }
}
