import type { VaultLayout } from '../graph/vault-layout'
import type { Fetch } from './cloudflare'
import type { CloudPlan, SyncFiles, SyncStorage } from './storage-plan'

/** An agent approved on Kore Cloud's consent page. */
export interface KoreCloudAgent {
  id: string
  name: string
  access: 'read' | 'write'
  /** ISO time it was approved. */
  createdAt: string
  /**
   * Where it signed in from (`claude.ai`, `chatgpt.com`, `grok.com`); null
   * for grants from before Worker 0.4.2, and missing from older Workers.
   */
  host?: string | null
}

interface RemoteNote {
  version: number
  source: string | null
}

export type DeviceKind = 'mac' | 'iphone' | 'ipad'

/** A device that syncs with Kore Cloud (see `apps/cloud/src/devices.ts`). */
export interface KoreCloudDevice {
  id: string
  name: string
  kind: DeviceKind
  /** ISO times. */
  createdAt: string
  lastSeenAt: string
}

/** What `GET /devices` answers: the devices and the database's size, split and cap. */
export interface KoreCloudDevices {
  devices: KoreCloudDevice[]
  storage: SyncStorage | null
  /** Attachments in R2 against its free tier; null while files are off, absent before 0.8.0. */
  files?: SyncFiles | null
}

/** What a Worker says about itself on `/info`. */
export interface KoreCloudInfo {
  name: string
  version: string
  files?: boolean
}

/** One entry of Kore Cloud's change feed; `source: null` is a deletion. */
export interface CloudChange {
  path: string
  source: string | null
  version: number
  seq: number
  /** The agent that wrote it, or null for the owner (this app, the CLI). */
  author: string | null
  /** The reason the agent gave for the write; absent from Workers before 0.8.3. */
  why?: string | null
  /** When Kore Cloud stored the write (its clock), ISO. */
  updatedAt?: string
  /** A deletion that is half of a move: where the note went (Worker 0.8.7). */
  movedTo?: string | null
}

/** A page of the change feed after a cursor. */
export interface CloudChangePage {
  changes: CloudChange[]
  cursor: number
  more: boolean
}

/** One compare-and-swap write: `source: null` deletes. */
export interface CloudWrite {
  path: string
  source: string | null
  /** The version this device last saw; 0 for a note it believes is new. */
  baseVersion: number
  meta?: { title: string; tags: string[]; text: string }
  /**
   * With a deletion: the note became private, so Kore Cloud forgets its
   * kept versions too (Worker 0.8.5; older Workers ignore it).
   */
  purge?: true
  /**
   * Why this app made the write (a restore): Kore Cloud then always keeps the
   * text it replaces (Worker 0.8.6; older Workers ignore it).
   */
  why?: string
}

/**
 * One earlier text of a note that Kore Cloud keeps (`note_versions`), with
 * the text itself. `device` names the app that wrote it (`owner`,
 * `owner:<app>`, `device:<id>`), null for agents and before Worker 0.8.6.
 */
export interface CloudKeptVersion {
  id: number
  path: string
  version: number
  /** The agent that wrote it; null for the owner's apps and paired devices. */
  author: string | null
  device?: string | null
  /** The reason its writer gave (an agent's why, a restore). */
  why?: string | null
  /** When it was written, and when the next write replaced or deleted it (ISO). */
  writtenAt: string
  replacedAt: string
  replacedBy: string | null
  /** The device whose write replaced or deleted it. */
  replacedByDevice?: string | null
  deleted: boolean
  /** Absent from the trash listing, and from history before Worker 0.8.6. */
  source?: string
}

/** Who wrote a note's current text in Kore Cloud, and when. */
export interface CloudLiveVersion {
  version: number
  author: string | null
  device: string | null
  why: string | null
  writtenAt: string
}

/** A note's history: who wrote its current text (null once deleted, or from an old Worker), then its kept texts, newest first. */
export interface CloudNoteHistory {
  live: CloudLiveVersion | null
  versions: CloudKeptVersion[]
}

/** What Kore Cloud did with one write. */
export type CloudWriteResult =
  | { path: string; status: 'ok'; version: number; seq: number }
  | { path: string; status: 'conflict'; version: number; source: string | null }
  | { path: string; status: 'rejected'; reason: string }

/** How this app names itself to Kore Cloud (`x-kore-client`). */
export const CLIENT_NAME = 'kore'

/** Why Kore Cloud held a deletion back (see `MASS_DELETION_REASON` in the Worker). */
export const MASS_DELETION_REASON = 'massDeletion'

/** The paths in a push's results that Kore Cloud held back as part of a mass deletion. */
export function heldPaths(
  results: readonly { path: string; status: string; reason?: string }[],
): string[] {
  return results.flatMap((result) =>
    result.status === 'rejected' && result.reason === MASS_DELETION_REASON ? [result.path] : [],
  )
}

/** A push's results; `paused` when deletions wait for the user's yes. */
export interface CloudPushResult {
  results: CloudWriteResult[]
  paused?: { deleted: number; tracked: number }
}

/** One entry of the file feed; `hash: null` is a deletion. */
export interface CloudFileChange {
  path: string
  hash: string | null
  size: number
  version: number
  seq: number
  author: string | null
  /** A deletion that is half of a move: where the file went (Worker 0.8.7). */
  movedTo?: string | null
}

export interface CloudFileChangePage {
  changes: CloudFileChange[]
  cursor: number
  more: boolean
}

/** Point `path` at a stored blob (`hash`), or delete it (`hash: null`). */
export interface CloudFileWrite {
  path: string
  hash: string | null
  size: number
  baseVersion: number
}

export type CloudFileWriteResult =
  | { path: string; status: 'ok'; version: number; seq: number }
  | { path: string; status: 'conflict'; version: number; hash: string | null; size: number }
  | { path: string; status: 'rejected'; reason: string }

export interface CloudFilePushResult {
  results: CloudFileWriteResult[]
  paused?: { deleted: number; tracked: number }
}

/**
 * What file sync needs from Kore Cloud (see `apps/cloud/src/files.ts`).
 * `fileChanges` answers null while attachments are off on the Worker (R2
 * not turned on, or a Worker older than 0.8.0).
 */
export interface CloudFileApi {
  fileChanges(since: number, limit?: number): Promise<CloudFileChangePage | null>
  pushFiles(writes: CloudFileWrite[], confirmDeletions?: boolean): Promise<CloudFilePushResult>
  uploadBlob(hash: string, bytes: Uint8Array<ArrayBuffer>): Promise<void>
  downloadBlob(hash: string): Promise<Uint8Array<ArrayBuffer>>
}

/** The part of {@link KoreCloud} two-way sync needs, so tests can fake it. */
export interface CloudSyncApi {
  changes(since: number, limit?: number): Promise<CloudChangePage>
  push(writes: CloudWrite[], confirmDeletions?: boolean): Promise<CloudPushResult>
}

/**
 * A client for one Kore Cloud Worker, authenticated with the owner key or a
 * paired device's key (sync and the device list only).
 */
export class KoreCloud implements CloudSyncApi, CloudFileApi {
  readonly #url: string
  readonly #key: string
  readonly #fetch: Fetch

  constructor(url: string, key: string, fetcher: Fetch = fetch) {
    this.#url = url.replace(/\/+$/, '')
    this.#key = key
    this.#fetch = fetcher
  }

  /**
   * Trade a pairing code for this device's own key. Throws a plain-words
   * error when the code expired or was already used.
   */
  static async claim(
    url: string,
    claim: { code: string; name: string; kind: DeviceKind },
    fetcher: Fetch = fetch,
  ): Promise<{ device: KoreCloudDevice; key: string }> {
    let response: Response
    try {
      response = await fetcher(`${url.replace(/\/+$/, '')}/devices/claim`, {
        method: 'POST',
        headers: { 'content-type': 'application/json' },
        body: JSON.stringify(claim),
      })
    } catch (cause) {
      throw new Error(
        `Kore Cloud didn’t answer at ${new URL(url).host}. Check this device is online, then try again.`,
        { cause },
      )
    }
    if (response.status === 410) {
      throw new Error('This code expired or was already used. Show a new one on your Mac.')
    }
    if (!response.ok) {
      throw new Error(`Kore Cloud could not add this device (HTTP ${response.status})`)
    }
    return (await response.json()) as { device: KoreCloudDevice; key: string }
  }

  async #request<T>(path: string, init: RequestInit = {}): Promise<T> {
    const response = await this.#fetch(`${this.#url}${path}`, {
      ...init,
      headers: {
        authorization: `Bearer ${this.#key}`,
        'content-type': 'application/json',
        // Which app holds the key, so the note history tells two apps on the
        // owner key apart (Worker 0.8.5).
        'x-kore-client': CLIENT_NAME,
      },
    })
    if (!response.ok) {
      throw new Error(
        `Kore Cloud ${path}: HTTP ${response.status} ${(await response.text()).slice(0, 300)}`,
      )
    }
    return (await response.json()) as T
  }

  /**
   * The Worker's `/info`, or null while it does not answer yet. `files` is
   * false while attachments are off (no R2), absent before Worker 0.8.0.
   */
  async info(): Promise<KoreCloudInfo | null> {
    try {
      const response = await this.#fetch(`${this.#url}/info`)
      return response.ok ? ((await response.json()) as KoreCloudInfo) : null
    } catch {
      return null
    }
  }

  /** Writes after `since`, oldest first. */
  async changes(since: number, limit = 200): Promise<CloudChangePage> {
    return await this.#request<CloudChangePage>(`/sync/changes?since=${since}&limit=${limit}`)
  }

  /** A note's kept texts, newest first, each with its text, and who wrote the current one. */
  async history(path: string, limit = 50): Promise<CloudNoteHistory> {
    const found = await this.#request<{
      live?: CloudLiveVersion | null
      versions: CloudKeptVersion[]
    }>(`/sync/history?path=${encodeURIComponent(path)}&limit=${limit}&source=1`)
    return { live: found.live ?? null, versions: found.versions }
  }

  /** One kept text, by its id (a trash entry's, to restore it). */
  async keptVersion(id: number): Promise<CloudKeptVersion & { source: string }> {
    return await this.#request<CloudKeptVersion & { source: string }>(`/sync/version?id=${id}`)
  }

  /** Notes deleted on any device that Kore Cloud still keeps, most recently deleted first. */
  async trash(limit = 100): Promise<CloudKeptVersion[]> {
    const { notes } = await this.#request<{ notes: CloudKeptVersion[] }>(
      `/sync/trash?limit=${limit}`,
    )
    return notes
  }

  /** Every note in Kore Cloud with its version, from the change feed. */
  async notes(): Promise<Map<string, RemoteNote>> {
    const notes = new Map<string, RemoteNote>()
    let since = 0
    for (;;) {
      const page = await this.changes(since, 500)
      for (const change of page.changes) {
        notes.set(change.path, { version: change.version, source: change.source })
      }
      if (!page.more) {
        return notes
      }
      since = page.cursor
    }
  }

  /** Compare-and-swap writes; `confirmDeletions` is the user's yes to a held mass deletion. */
  async push(writes: CloudWrite[], confirmDeletions = false): Promise<CloudPushResult> {
    return await this.#request<CloudPushResult>('/sync/push', {
      method: 'POST',
      body: JSON.stringify({ writes, ...(confirmDeletions ? { confirmDeletions } : {}) }),
    })
  }

  /** File writes after `since`, or null while attachments are off on the Worker. */
  async fileChanges(since: number, limit = 200): Promise<CloudFileChangePage | null> {
    const response = await this.#fetch(
      `${this.#url}/sync/files/changes?since=${since}&limit=${limit}`,
      { headers: { authorization: `Bearer ${this.#key}` } },
    )
    // 503: R2 is off. 404: a Worker from before files.
    if (response.status === 503 || response.status === 404) {
      return null
    }
    if (!response.ok) {
      throw new Error(`Kore Cloud /sync/files/changes: HTTP ${response.status}`)
    }
    return (await response.json()) as CloudFileChangePage
  }

  /** Compare-and-swap file writes; every named blob must be uploaded first. */
  async pushFiles(
    writes: CloudFileWrite[],
    confirmDeletions = false,
  ): Promise<CloudFilePushResult> {
    return await this.#request<CloudFilePushResult>('/sync/files/push', {
      method: 'POST',
      body: JSON.stringify({ writes, ...(confirmDeletions ? { confirmDeletions } : {}) }),
    })
  }

  /** Store a file's bytes under their SHA-256; a blob already there is not sent again. */
  async uploadBlob(hash: string, bytes: Uint8Array<ArrayBuffer>): Promise<void> {
    const stored = await this.#fetch(`${this.#url}/sync/files/blob/${hash}`, {
      method: 'HEAD',
      headers: { authorization: `Bearer ${this.#key}` },
    })
    if (stored.ok) {
      return
    }
    const response = await this.#fetch(`${this.#url}/sync/files/blob/${hash}`, {
      method: 'PUT',
      headers: {
        authorization: `Bearer ${this.#key}`,
        'content-type': 'application/octet-stream',
      },
      body: bytes,
    })
    if (!response.ok) {
      throw new Error(`Kore Cloud could not store a file (HTTP ${response.status})`)
    }
  }

  /** A blob's bytes. */
  async downloadBlob(hash: string): Promise<Uint8Array<ArrayBuffer>> {
    const response = await this.#fetch(`${this.#url}/sync/files/blob/${hash}`, {
      headers: { authorization: `Bearer ${this.#key}` },
    })
    if (!response.ok) {
      throw new Error(`Kore Cloud could not send a file (HTTP ${response.status})`)
    }
    return new Uint8Array(await response.arrayBuffer())
  }

  /** A pairing code for a new device (owner key only), valid ten minutes. */
  async startPairing(): Promise<{ code: string; expiresAt: string }> {
    return await this.#request<{ code: string; expiresAt: string }>('/devices/pair', {
      method: 'POST',
    })
  }

  /** The devices that sync this vault, and how much of the database it uses. */
  async devices(): Promise<KoreCloudDevices> {
    return await this.#request<KoreCloudDevices>('/devices')
  }

  /** Tells Kore Cloud the user's Cloudflare plan (owner key only), which sets the space cap. */
  async setPlan(plan: CloudPlan): Promise<void> {
    await this.#request<{ plan: CloudPlan }>('/storage/plan', {
      method: 'PUT',
      body: JSON.stringify({ plan }),
    })
  }

  /**
   * Publish this Mac's vault layout (what `.obsidian/` and `.kore.json` say,
   * which never sync as hidden files), so a phone files new notes, dailies
   * and attachments where this Mac would (Worker 0.9.6). A Worker older than
   * that answers 404, which counts as nothing to do.
   */
  async publishLayout(layout: VaultLayout, signal?: AbortSignal): Promise<void> {
    const response = await this.#fetch(`${this.#url}/sync/layout`, {
      method: 'PUT',
      ...(signal === undefined ? {} : { signal }),
      headers: {
        authorization: `Bearer ${this.#key}`,
        'content-type': 'application/json',
        'x-kore-client': CLIENT_NAME,
      },
      body: JSON.stringify({ layout }),
    })
    if (!response.ok && response.status !== 404) {
      throw new Error(`Kore Cloud could not store the vault layout (HTTP ${response.status})`)
    }
  }

  /**
   * Take a device off this Kore Cloud: its key stops working at once. The
   * owner removes any device; a paired device only itself (Worker 0.8.8).
   * One already gone counts as removed.
   */
  async removeDevice(id: string): Promise<void> {
    const response = await this.#fetch(`${this.#url}/devices/${encodeURIComponent(id)}`, {
      method: 'DELETE',
      headers: { authorization: `Bearer ${this.#key}` },
    })
    if (!response.ok && response.status !== 404) {
      throw new Error(`Kore Cloud could not remove the device (HTTP ${response.status})`)
    }
  }

  /** The agents approved on the consent page, newest first. */
  async agents(): Promise<KoreCloudAgent[]> {
    const { agents } = await this.#request<{ agents: KoreCloudAgent[] }>('/agents')
    return agents
  }

  /** Disconnect one agent: its tokens stop working at once. */
  async revokeAgent(id: string): Promise<void> {
    const response = await this.#fetch(`${this.#url}/agents/${encodeURIComponent(id)}`, {
      method: 'DELETE',
      headers: { authorization: `Bearer ${this.#key}` },
    })
    if (!response.ok && response.status !== 404) {
      throw new Error(`Kore Cloud could not disconnect the agent (HTTP ${response.status})`)
    }
  }
}
